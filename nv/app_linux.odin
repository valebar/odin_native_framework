#+build linux:default
#+private
package nv

// Linux (GTK) app backend. GtkApplication emits `activate` once GTK is ready, and that is
// where the root page is built (like UIApplicationMain on iOS). The app quits when the window
// closes. The window gets a GtkHeaderBar with a back button and the page's action buttons, and a
// GtkOverlay whose main child is a GtkStack holding the pages (nav_linux.odin); dialogs are
// overlay children (dialog_linux.odin), styled by the CSS below. GTK hides a fullscreen window's
// titlebar, and the header bar is the app's bar (back, menu, actions), so while the window is
// fullscreen (a kiosk compositor: Weston's kiosk-shell, cage), and always in Window_Mode.Kiosk
// (maximized and undecorated), the bar sits atop the content instead, without the window's buttons
// (app_gtk4_linux.odin / app_gtk3_linux.odin, which also hold what each version's CSS needs on top
// of NV_CSS and how the window's size is watched).

import "base:runtime"
import "core:log"
import "core:os"
import "core:strings"

@(private) g_linux: struct {
	ctx:    runtime.Context,
	app:    ^GtkApplication,
	window: ^GtkWidget,
	header: ^GtkWidget, // the title bar
	content: ^GtkWidget, // the window child: the header while fullscreen, then the overlay
	header_in_content: bool,
	titlebar: ^GtkWidget, // GTK 3: the window's titlebar, a box holding the header while not fullscreen
	back:   ^GtkWidget, // header bar back button, visible on pushed pages
	menu:   ^GtkWidget, // header bar menu button, visible on a root page with a drawer (nav_shows_menu)
	actions: [dynamic]^GtkWidget, // the top page's action buttons, packed at the end of the header
	leading: ^GtkWidget, // after back / menu: holds the top page's bar_leading
	leading_view: ^GtkWidget, // that view, nil for none
	trailing: ^GtkWidget, // before the actions: holds the top page's bar_trailing (owned: re-packed with them)
	trailing_view: ^GtkWidget, // that view, nil for none
	overlay: ^GtkWidget, // the stack below, dialogs on top
	stack:  ^GtkWidget, // one child per page
	dying:  [dynamic]Linux_Dying, // popped pages waiting for the slide animation to end
}

// GTK's default theme has no card style (libadwaita's .card), so the dialog brings its own,
// from the theme's named colors.
@(private) NV_CSS :: `
.nv-scrim  { background-color: rgba(0, 0, 0, 0.4); }
entry.nv-plain { outline: none; border: none; box-shadow: none; background: none; }
.nv-dialog { background-color: @theme_base_color; color: @theme_fg_color; border: 1px solid @borders;
             border-radius: 12px; box-shadow: 0 6px 24px rgba(0, 0, 0, 0.3); }
.nv-dialog.nv-light { background-color: #ffffff; color: #000000; border-color: rgba(0, 0, 0, 0.15); }
.nv-dialog.nv-light entry { background-color: #ffffff; color: #000000; border-color: #c0bfbc; }
.nv-dialog.nv-light entry > text > placeholder { color: rgba(0, 0, 0, 0.45); }
.nv-dialog.nv-light button:not(.nv-accent):not(.nv-kind) { background-image: none; background-color: #f0f0f0; color: #000000;
             border-color: #c0bfbc; }
.nv-dialog.nv-light button:not(.nv-accent):not(.nv-kind):hover { background-color: #e6e6e6; }
.nv-dialog.nv-light textview, .nv-dialog.nv-light textview text { background-color: #ffffff; color: #000000; }
.nv-dialog.nv-light scrolledwindow { border-color: #c0bfbc; }
.nv-dialog.nv-light check:not(:checked):not(:indeterminate), .nv-dialog.nv-light radio:not(:checked) { background-image: none; background-color: #ffffff;
             border: 1px solid #8a8a8a; }
.nv-dialog.nv-light popover > contents, .nv-dialog.nv-light popover > arrow { background-color: #ffffff; color: #000000; }
.nv-dialog.nv-light popover listview { background: none; color: #000000; }
.nv-dialog.nv-light popover row:hover, .nv-dialog.nv-light popover modelbutton:hover { background-color: rgba(0, 0, 0, 0.06); }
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
	id: cstring = g_app_id != "" ? strings.clone_to_cstring(g_app_id, context.temp_allocator) : nil
	if id != nil && !bool(g_application_id_is_valid(id)) { // gtk_application_new would return nil
		log.warnf("invalid app id %q, ignored", g_app_id)
		id = nil
	}
	if id != nil do g_set_prgname(id) // GTK 3 names the Wayland app id after it, GTK 4 after the application's
	app := gtk_application_new(id, G_APPLICATION_NON_UNIQUE)
	g_linux.app = app
	g_signal_connect(app, "activate", rawptr(on_activate), nil)
	g_application_run(app, 0, nil)
	quit_notify()
	g_object_unref(app)
}

// Icons the GTK theme lacks (Adwaita has no hub; the others are bundled so they look alike everywhere), as Material's paths: symbolic SVGs in
// <user cache>/nv-icons (rewritten at every start, so a killed app leaves nothing behind) on the
// icon theme's search path, so gtk_icon_names can name them like any theme icon; GTK 3 recolours a
// *-symbolic.svg with the widget's foreground. GTK 4 draws them itself (gtk4_linux.odin's
// bundled_icon_path): not every GTK 4 recolours them.
@(private) LINUX_BUNDLED_ICONS := [?]struct{name, path: string}{
	{"nv-hub-symbolic", MATERIAL_HUB_PATH},
	{"nv-person-add-symbolic", MATERIAL_PERSON_ADD_PATH},
	{"nv-shield-symbolic", MATERIAL_SHIELD_PATH},
	{"nv-calendar-symbolic", MATERIAL_CALENDAR_PATH},
	{"nv-verified-symbolic", MATERIAL_VERIFIED_PATH},
	{"nv-download-symbolic", MATERIAL_DOWNLOAD_PATH},
	{"nv-help-symbolic", MATERIAL_HELP_PATH},
	{"nv-copy-symbolic", MATERIAL_COPY_PATH},
	{"nv-upload-symbolic", MATERIAL_UPLOAD_PATH},
	{"nv-save-symbolic", MATERIAL_SAVE_PATH},
	{"nv-swap-symbolic", MATERIAL_SWAP_PATH},
	{"nv-lock-reset-symbolic", MATERIAL_LOCK_RESET_PATH},
	{"nv-check-symbolic", MATERIAL_DONE_PATH}, // a checked menu item's mark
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
	gx_icon_search_path_add(strings.clone_to_cstring(dir, context.temp_allocator))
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
	linux_watch_window_size(wnd)
	gx_on_press(wnd, rawptr(on_window_pressed), nil, capture = true)

	header := gx_header_bar_new() // shows the window title
	// A canvas in the bar expands: the header would take half the window in the content (fullscreen,
	// kiosk), the leading / trailing box the title's room.
	gtk_widget_set_vexpand(header, false)
	back := gx_button_new_from_icon_name("go-previous-symbolic")
	gtk_widget_set_visible(back, false)
	g_signal_connect(back, "clicked", rawptr(on_back_clicked), nil)
	gtk_header_bar_pack_start(header, back)
	menu := gx_button_new_from_icon_name(gtk_icon_names[.Menu])
	gtk_widget_set_visible(menu, false)
	g_signal_connect(menu, "clicked", rawptr(on_menu_clicked), nil)
	gtk_header_bar_pack_start(header, menu)
	g_linux.menu = menu
	leading := gx_box_new(.Horizontal, 0)
	gtk_widget_set_valign(leading, .Center)
	gtk_widget_set_hexpand(leading, false)
	gtk_header_bar_pack_start(header, leading)
	g_linux.leading = leading
	trailing := gx_box_new(.Horizontal, 0)
	gtk_widget_set_valign(trailing, .Center)
	gtk_widget_set_hexpand(trailing, false)
	g_object_ref_sink(trailing) // nav_rebuild_actions takes it out and packs it again after the actions
	gtk_header_bar_pack_end(header, trailing)
	g_linux.trailing = trailing
	g_linux.header = header
	g_linux.back = back

	stack := gx_stack_new()
	gtk_stack_set_transition_type(stack, .Slide_Left_Right)
	g_signal_connect(stack, "notify::transition-running", rawptr(on_transition_running), nil)
	overlay := gx_overlay_new()
	gx_overlay_set_child(overlay, stack)
	g_signal_connect(overlay, "get-child-position", rawptr(on_dialog_position), nil)
	content := gx_box_new(.Vertical, 0)
	gtk_widget_set_vexpand(overlay, true)
	gx_box_append(content, overlay)
	gx_window_set_child(wnd, content)
	g_linux.content = content
	linux_titlebar_install(wnd) // the header, and its move while the window is fullscreen
	g_linux.overlay = overlay
	g_linux.stack = stack

	css := gtk_css_provider_new() // NV_CSS, the accent and the text styles (theme_linux.odin)
	g_theme_linux.css = css
	theme_css_reload()
	gx_css_provider_add(css)
	theme_start()

	nav_show_root()
	mode := g_window.mode
	if mode == .Normal && os.get_env("NV_FULLSCREEN", context.temp_allocator) == "1" do mode = .Fullscreen
	#partial switch mode {
	case .Fullscreen:
		gtk_window_fullscreen(wnd)
	case .Kiosk:
		linux_header_update(false)
		gtk_window_set_decorated(wnd, false)
		gtk_window_maximize(wnd)
	}
	gtk_window_present(wnd)
}

// The header atop the content while the window is fullscreen (GTK hides its titlebar) and always in
// a kiosk, else in the titlebar (gx_header_move per GTK version). A kiosk can't be closed from it.
linux_header_update :: proc(fullscreen: bool) {
	in_content := fullscreen || g_window.mode == .Kiosk
	if in_content == g_linux.header_in_content do return
	header := g_linux.header
	g_object_ref(header) // across the move: each parent drops its reference as it lets go
	gx_header_move(header, in_content)
	g_object_unref(header)
	g_linux.header_in_content = in_content
	linux_header_visibility()
}

@(private)
_immersive_changed :: proc() {}

// Whether the window's focus is w or inside it (GTK 4: an entry's is its GtkText).
@(private)
linux_focus_within :: proc "contextless" (w: ^GtkWidget) -> bool {
	f := gx_window_get_focus(g_linux.window)
	return f != nil && (f == w || bool(gtk_widget_is_ancestor(f, w)))
}

// Drops the window's focus if it is w or inside it. GTK's Wayland input method binds its protocol
// after the first focus, asynchronously; a focus-out before that keeps the entry's context as its
// current one, which the protocol's next event uses after the entry is gone. The sync (a roundtrip)
// binds it, so the focus-out clears it.
@(private)
linux_unfocus_within :: proc "contextless" (w: ^GtkWidget) {
	if !linux_focus_within(w) do return
	gdk_display_sync(gdk_display_get_default())
	gx_window_set_focus(g_linux.window, nil)
}

// A press outside the focused entry unfocuses it (Flutter's onTapOutside), which hides an on-screen keyboard.
@(private)
on_window_pressed :: proc "c" (gesture: ^GtkEventController, _: i32, x, y: f64, _: gpointer) {
	wnd := g_linux.window
	focus := gx_window_get_focus(wnd)
	if focus == nil do return
	entry := gtk_widget_get_ancestor(focus, gtk_entry_get_type()) // GTK 4: the focus is the entry's GtkText
	if entry == nil do return
	target := gx_press_target(gesture, x, y)
	if target != nil && gtk_widget_get_ancestor(target, gtk_entry_get_type()) == entry do return
	linux_unfocus_within(entry)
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
