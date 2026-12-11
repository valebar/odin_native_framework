#+build linux:default
#+private
package nv

// Linux navigation backend: pages are children of a GtkStack that slides between them, the
// window title is the page title (shown by the header bar), the header bar's back button appears
// on pushed pages and the top page's actions are buttons packed at the header bar's end. A page with
// its bar hidden empties the header bar (no title, back, menu, leading, trailing, actions), which
// keeps the window's buttons while it is the titlebar, and hides it while it sits atop the content.

import "core:strings"

// GTK icon names by Icon; "" shows the title as text.
@(private) gtk_icon_names := [Icon]cstring{
	.None     = "",
	.Add      = "list-add-symbolic",
	.Edit     = "document-edit-symbolic",
	.Delete   = "user-trash-symbolic",
	.Search   = "system-search-symbolic",
	.Share    = "emblem-shared-symbolic",
	.Settings = "emblem-system-symbolic",
	.Refresh  = "view-refresh-symbolic",
	.Done     = "emblem-ok-symbolic",
	.Info     = "dialog-information-symbolic",
	.More     = "view-more-symbolic",
	.Close    = "window-close-symbolic",
	.Menu     = "open-menu-symbolic",
	.Home     = "go-home-symbolic",
	.Star     = "starred-symbolic",
	.Person   = "avatar-default-symbolic",
	.Hub      = "nv-hub-symbolic", // bundled (app_linux.odin): the theme has no hub
	.Person_Add= "nv-person-add-symbolic", // bundled
	.Shield    = "nv-shield-symbolic", // bundled
	.Calendar  = "nv-calendar-symbolic", // bundled
	.Verified  = "nv-verified-symbolic", // bundled
	.Download  = "nv-download-symbolic", // bundled
	.Help      = "nv-help-symbolic", // bundled
	.Copy = "nv-copy-symbolic", // bundled
	.Upload = "nv-upload-symbolic", // bundled
	.Save = "nv-save-symbolic", // bundled
	.Swap = "nv-swap-symbolic", // bundled
	.Lock_Reset = "nv-lock-reset-symbolic", // bundled
}

@(private)
_nav_push :: proc(e: ^Page_State) {
	host := gx_holder_new() // its allocation is the page's size (holder_allocated)
	g_object_set_data(host, "nv-page", e)
	gx_box_append(host, (^GtkWidget)(e.root))
	e.native = host
	gx_stack_add(g_linux.stack, host) // the stack owns the page from here on
	gtk_stack_set_visible_child(g_linux.stack, host) // a later child: slides left
	nav_update_chrome(e)
}

@(private)
_nav_pop :: proc(top, below: ^Page_State) -> bool {
	gtk_stack_set_visible_child(g_linux.stack, (^GtkWidget)(below.native)) // an earlier child: slides right
	nav_update_chrome(below)
	return true
}

// A popped page and its scope, until the slide ends.
@(private) Linux_Dying :: struct {
	root:  ^GtkWidget,
	scope: ^Scope,
}

// Removing a page from the stack while it slides out would cut the animation short (and could
// finalize a button inside its own "clicked" emission), so it waits for the transition to end; the
// sliding page still draws and lays out, so its scope waits with it.
@(private)
_nav_release :: proc(e: ^Page_State) {
	root := (^GtkWidget)(e.native)
	g_object_set_data(root, "nv-page", nil) // the handle goes after on_pop
	if gtk_stack_get_transition_running(g_linux.stack) {
		append(&g_linux.dying, Linux_Dying{root, e.scope})
	} else {
		gx_stack_remove(g_linux.stack, root) // drops the stack's reference: the page tree is finalized
		scope_retire(e.scope)
	}
}

// The header bar shows the top page only; a lower page's changes are picked up when it is shown again.
@(private)
_nav_chrome_changed :: proc(e: ^Page_State, parts: Chrome_Parts) {
	if e != g_nav[len(g_nav) - 1] do return
	if .Bar_Hidden in parts {
		nav_update_chrome(e)
		return
	}
	if .Title in parts do nav_set_title(e)
	if .Leading in parts do nav_set_leading(e)
	if .Trailing in parts do nav_set_trailing(e)
	if .Actions in parts do nav_rebuild_actions(e)
	if .Menu in parts do gtk_widget_set_visible(g_linux.menu, gboolean(nav_shows_menu(e) && !e.bar_hidden))
}

@(private)
nav_update_chrome :: proc(e: ^Page_State) {
	nav_set_title(e)
	gtk_widget_set_visible(g_linux.back, len(g_nav) > 1 && !e.bar_hidden)
	gtk_widget_set_visible(g_linux.menu, gboolean(nav_shows_menu(e) && !e.bar_hidden))
	gtk_widget_set_visible(g_linux.leading, gboolean(!e.bar_hidden))
	gtk_widget_set_visible(g_linux.trailing, gboolean(!e.bar_hidden))
	nav_set_leading(e)
	nav_set_trailing(e)
	nav_rebuild_actions(e)
	linux_header_visibility()
}

// The header goes with the top page's bar only while it sits atop the content: as the titlebar it
// carries the window's buttons.
@(private)
linux_header_visibility :: proc() {
	if len(g_nav) == 0 do return
	gtk_widget_set_visible(g_linux.header, gboolean(!(g_linux.header_in_content && g_nav[len(g_nav) - 1].bar_hidden)))
}

// The holder after back / menu shows the page's bar_leading. Taking a view out of it drops the
// holder's reference, so the first time a view is shown it gets one of its own, released with its
// page's scope.
@(private)
nav_set_leading :: proc(e: ^Page_State) {
	v := (^GtkWidget)(e.bar_leading)
	if v == g_linux.leading_view do return
	if g_linux.leading_view != nil do gx_box_remove(g_linux.leading, g_linux.leading_view)
	g_linux.leading_view = v
	if v == nil do return
	if g_object_get_data(v, "nv-bar") == nil {
		g_object_ref_sink(v)
		g_object_set_data(v, "nv-bar", v)
		scope_on_dispose_in(e.scope, unref_widget, v)
	}
	gx_box_append(g_linux.leading, v)
}

// The holder before the actions shows the page's bar_trailing, by nav_set_leading's rules.
@(private)
nav_set_trailing :: proc(e: ^Page_State) {
	v := (^GtkWidget)(e.bar_trailing)
	if v == g_linux.trailing_view do return
	if g_linux.trailing_view != nil do gx_box_remove(g_linux.trailing, g_linux.trailing_view)
	g_linux.trailing_view = v
	if v == nil do return
	if g_object_get_data(v, "nv-bar") == nil {
		g_object_ref_sink(v)
		g_object_set_data(v, "nv-bar", v)
		scope_on_dispose_in(e.scope, unref_widget, v)
	}
	gx_box_append(g_linux.trailing, v)
}

// The core sizes the top page's bar views: their size requests (the bar holders centre them).
@(private)
nav_bar_view_place :: proc(v: View, r: Rect) -> bool {
	if len(g_nav) == 0 do return false
	e := g_nav[len(g_nav) - 1]
	if v != e.bar_leading && v != e.bar_trailing do return false
	_, _, w, h := gtk_px_rect(r)
	gtk_widget_set_size_request((^GtkWidget)(v), w, h)
	return true
}

@(private)
unref_widget :: proc(data: rawptr) {
	g_object_unref(data)
}

@(private)
nav_set_title :: proc(e: ^Page_State) {
	gx_set_title(strings.clone_to_cstring(e.bar_hidden ? "" : e.page.title, context.temp_allocator))
}

@(private)
nav_rebuild_actions :: proc(e: ^Page_State) {
	// The header bar drops its reference on remove, so each button holds one of its own (ref_sink at
	// creation) until an idle callback: this often runs inside one of these buttons' own "clicked"
	// emission, and a finalized button is not allowed there.
	for b in g_linux.actions {
		gx_header_bar_remove(g_linux.header, b)
		g_idle_add_full(GDK_PRIORITY_REDRAW, unref_widget_idle, b, nil) // as _post_timer: frames and posts starve a lower one
	}
	clear(&g_linux.actions)
	gx_header_bar_remove(g_linux.header, g_linux.trailing) // packed again last, so it stays left of the actions

	// pack_end packs right to left, so the declared order is packed reversed to read left to right.
	#reverse for h in e.actions {
		icon := gtk_icon_names[h.action.icon]
		title := strings.clone_to_cstring(h.action.title, context.temp_allocator)
		b: ^GtkWidget
		if icon != "" {
			b = gx_button_new_from_icon_name(icon)
			gtk_widget_set_tooltip_text(b, title)
		} else {
			b = gx_button_new_with_label(title)
		}
		g_object_ref_sink(b)
		g_signal_connect(b, "clicked", rawptr(on_action_clicked), h)
		gtk_widget_set_sensitive(b, dialog_top_modal() == nil) // a modal dialog keeps the bar disabled
		if e.bar_hidden do gtk_widget_set_visible(b, false)
		gtk_header_bar_pack_end(g_linux.header, b)
		append(&g_linux.actions, b)
	}
	gtk_header_bar_pack_end(g_linux.header, g_linux.trailing)
}

@(private)
on_action_clicked :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Action_Handle)(user)
	context = h.ctx
	action_notify(h)
}

@(private)
unref_widget_idle :: proc "c" (data: gpointer) -> gboolean {
	g_object_unref(data)
	return G_SOURCE_REMOVE
}

@(private)
on_transition_running :: proc "c" (_: ^GObject, _: rawptr, _: gpointer) {
	context = g_linux.ctx
	if gtk_stack_get_transition_running(g_linux.stack) do return
	for d in g_linux.dying {
		gx_stack_remove(g_linux.stack, d.root)
		scope_retire(d.scope)
	}
	clear(&g_linux.dying)
}
