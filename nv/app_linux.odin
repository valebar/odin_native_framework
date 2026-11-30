#+build linux:default
#+private
package nv

// Linux (GTK4) app backend. GtkApplication emits `activate` once GTK is ready, and that is
// where the root page is built (like UIApplicationMain on iOS). The app quits when the window
// closes. The window gets a GtkHeaderBar with a back button and the page's action buttons, and a
// GtkOverlay whose main child is a GtkStack holding the pages (nav_linux.odin); dialogs are
// overlay children (dialog_linux.odin), styled by the CSS below. GTK hides a fullscreen window's
// titlebar, and the header bar is the app's bar (back, menu, actions), so while the window is
// fullscreen (a kiosk compositor: Weston's kiosk-shell, cage) the bar sits atop the content
// instead, without the window's close button (on_fullscreened).

import "base:runtime"
import "core:os"
import "core:strings"

@(private) g_linux: struct {
	ctx:    runtime.Context,
	app:    ^GtkApplication,
	window: ^GtkWidget,
	header: ^GtkWidget, // the title bar
	content: ^GtkWidget, // the window child: the header while fullscreen, then the overlay
	header_in_content: bool,
	back:   ^GtkWidget, // header bar back button, visible on pushed pages
	menu:   ^GtkWidget, // header bar menu button, visible on a root page with a drawer (nav_shows_menu)
	actions: [dynamic]^GtkWidget, // the top page's action buttons, packed at the end of the header
	leading: ^GtkWidget, // after back / menu: holds the top page's bar_leading
	leading_view: ^GtkWidget, // that view, nil for none
	overlay: ^GtkWidget, // the stack below, dialogs on top
	stack:  ^GtkWidget, // one child per page
	dying:  [dynamic]Linux_Dying, // popped pages waiting for the slide animation to end
}

// GTK4's default theme has no card style (libadwaita's .card), so the dialog brings its own,
// from the theme's named colors.
@(private) NV_CSS :: `
.nv-scrim  { background-color: rgba(0, 0, 0, 0.4); }
.nv-dialog { background-color: @theme_base_color; color: @theme_fg_color; border: 1px solid @borders;
             border-radius: 12px; padding: 16px; box-shadow: 0 6px 24px rgba(0, 0, 0, 0.3); }
.nv-dialog.nv-light { background-color: #ffffff; color: #000000; border-color: rgba(0, 0, 0, 0.15); }
.nv-dialog.nv-light entry { background-color: #ffffff; color: #000000; border-color: #c0bfbc; }
.nv-dialog.nv-light entry > text > placeholder { color: rgba(0, 0, 0, 0.45); }
.nv-dialog.nv-light button:not(.nv-accent) { background-image: none; background-color: #f0f0f0; color: #000000;
             border-color: #c0bfbc; }
.nv-dialog.nv-light button:not(.nv-accent):hover { background-color: #e6e6e6; }
button.nv-fab { min-width: 56px; min-height: 56px; padding: 0; border-radius: 28px; color: white;
                background-image: none; background-color: @theme_selected_bg_color;
                box-shadow: 0 3px 8px rgba(0, 0, 0, 0.35); }
button.nv-fab:hover  { background-color: mix(@theme_selected_bg_color, white, 0.1); }
button.nv-fab.nv-extended { padding: 0 20px; }
.nv-tabbar { background-color: @theme_bg_color; border-top: 1px solid @borders; padding: 4px; }
.nv-tabbar button { padding: 4px 0; }
.nv-tabbar button:checked { background: none; color: @theme_selected_bg_color; }
`

@(private)
_run :: proc() {
	g_linux.ctx = context
	curl_global_init(CURL_GLOBAL_DEFAULT) // before any download thread (image_linux.odin)
	app := gtk_application_new(nil, G_APPLICATION_DEFAULT_FLAGS)
	g_linux.app = app
	g_signal_connect(app, "activate", rawptr(on_activate), nil)
	g_application_run(app, 0, nil)
	quit_notify()
	g_object_unref(app)
}

// Icons the GTK theme lacks (Adwaita has no hub; the others are bundled so they look alike everywhere), as Material's paths: symbolic SVGs in
// <user cache>/nv-icons (rewritten at every start, so a killed app leaves nothing behind) on the
// icon theme's search path, so gtk_icon_names can name them like any theme icon; GTK recolours a
// *-symbolic.svg with the widget's foreground.
@(private) LINUX_BUNDLED_ICONS := [?]struct{name, path: string}{
	{"nv-hub-symbolic", MATERIAL_HUB_PATH},
	{"nv-person-add-symbolic", MATERIAL_PERSON_ADD_PATH},
	{"nv-shield-symbolic", MATERIAL_SHIELD_PATH},
	{"nv-calendar-symbolic", MATERIAL_CALENDAR_PATH},
	{"nv-verified-symbolic", MATERIAL_VERIFIED_PATH},
	{"nv-download-symbolic", MATERIAL_DOWNLOAD_PATH},
	{"nv-help-symbolic", MATERIAL_HELP_PATH},
}

@(private)
linux_add_icons :: proc() {
	cache, err := os.user_cache_dir(context.temp_allocator)
	if err != nil do return // the bundled icons fall back to the action titles' text
	dir := strings.concatenate({cache, "/nv-icons"}, context.temp_allocator)
	if os.make_directory_all(dir) != nil && !os.exists(dir) do return
	for icon in LINUX_BUNDLED_ICONS {
		svg := strings.concatenate({`<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 24 24"><path fill="#2e3436" d="`, icon.path, `"/></svg>`}, context.temp_allocator)
		_ = os.write_entire_file(strings.concatenate({dir, "/", icon.name, ".svg"}, context.temp_allocator), svg) // a missing one shows the title
	}
	gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), strings.clone_to_cstring(dir, context.temp_allocator))
}

@(private)
on_activate :: proc "c" (app: ^GtkApplication, _: gpointer) {
	context = g_linux.ctx
	callback_enter()
	defer callback_exit()
	linux_add_icons() // before the first button names one

	wnd := gtk_application_window_new(app)
	w, h := window_initial_size()
	gtk_window_set_default_size(wnd, i32(w), i32(h))
	g_linux.window = wnd
	// GTK 4 keeps the default size at the window's size as it is resized (what saving it relies on).
	g_signal_connect(wnd, "notify::default-width", rawptr(on_window_default_size), nil)
	g_signal_connect(wnd, "notify::default-height", rawptr(on_window_default_size), nil)

	header := gtk_header_bar_new() // shows the window title
	back := gtk_button_new_from_icon_name("go-previous-symbolic")
	gtk_widget_set_visible(back, false)
	g_signal_connect(back, "clicked", rawptr(on_back_clicked), nil)
	gtk_header_bar_pack_start(header, back)
	menu := gtk_button_new_from_icon_name(gtk_icon_names[.Menu])
	gtk_widget_set_visible(menu, false)
	g_signal_connect(menu, "clicked", rawptr(on_menu_clicked), nil)
	gtk_header_bar_pack_start(header, menu)
	g_linux.menu = menu
	leading := gtk_box_new(.Horizontal, 0)
	gtk_widget_set_valign(leading, .Center)
	gtk_header_bar_pack_start(header, leading)
	g_linux.leading = leading
	gtk_window_set_titlebar(wnd, header)
	g_linux.header = header
	g_linux.back = back

	stack := gtk_stack_new()
	gtk_stack_set_transition_type(stack, .Slide_Left_Right)
	g_signal_connect(stack, "notify::transition-running", rawptr(on_transition_running), nil)
	overlay := gtk_overlay_new()
	gtk_overlay_set_child(overlay, stack)
	g_signal_connect(overlay, "get-child-position", rawptr(on_dialog_position), nil)
	content := gtk_box_new(.Vertical, 0)
	gtk_widget_set_vexpand(overlay, true)
	gtk_box_append(content, overlay)
	gtk_window_set_child(wnd, content)
	g_signal_connect(wnd, "notify::fullscreened", rawptr(on_fullscreened), nil)
	g_linux.content = content
	g_linux.overlay = overlay
	g_linux.stack = stack

	css := gtk_css_provider_new() // NV_CSS, the accent and the text styles (theme_linux.odin)
	g_theme_linux.css = css
	theme_css_reload()
	gtk_style_context_add_provider_for_display(gdk_display_get_default(), css, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION)
	theme_start()

	nav_show_root()
	if os.get_env("NV_FULLSCREEN", context.temp_allocator) == "1" do gtk_window_fullscreen(wnd) // experiment: kiosk boards
	gtk_window_present(wnd)
}

// The header bar moves into the content while the window is fullscreen and back after. The
// titlebar is never unset: gtk_window_set_titlebar(NULL) unmaps and maps the window again, so an
// empty box stands in (hidden like any fullscreen titlebar). A kiosk can't be closed from the bar.
@(private)
on_fullscreened :: proc "c" (wnd: ^GtkWidget, _: rawptr, _: gpointer) {
	context = g_linux.ctx
	full := bool(gtk_window_is_fullscreen(wnd))
	if full == g_linux.header_in_content do return
	header := g_linux.header
	g_object_ref(header) // across the move: each parent drops its reference as it lets go
	if full {
		gtk_window_set_titlebar(wnd, gtk_box_new(.Horizontal, 0))
		gtk_box_prepend(g_linux.content, header)
	} else {
		gtk_box_remove(g_linux.content, header)
		gtk_window_set_titlebar(wnd, header)
	}
	gtk_header_bar_set_show_title_buttons(header, gboolean(!full))
	g_object_unref(header)
	g_linux.header_in_content = full
}

@(private)
on_back_clicked :: proc "c" (_: ^GtkWidget, _: gpointer) {
	context = g_linux.ctx
	nav_back_notify()
}

@(private)
on_menu_clicked :: proc "c" (_: ^GtkWidget, _: gpointer) {
	context = g_linux.ctx
	nav_menu_notify()
}

// g_application_run returns, then the quit handler runs.
@(private)
_quit :: proc() {
	if g_linux.app != nil do g_application_quit(g_linux.app)
}

@(private)
on_window_default_size :: proc "c" (wnd: ^GtkWidget, _: rawptr, _: gpointer) {
	context = g_linux.ctx
	w, h: i32
	gtk_window_get_default_size(wnd, &w, &h)
	window_size_notify(f64(w), f64(h))
}
