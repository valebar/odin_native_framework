#+build linux:default
#+private
package nv

// GTK 4's window: the header bar is the titlebar, moved into the content while the window is
// fullscreen (notify::fullscreened), and GTK 4 keeps the default size at the window's size as it
// is resized, which is what window_size_notify reports.

when NV_GTK == 4 {

// What GTK 4 needs on top of NV_CSS (app_linux.odin): nothing.
NV_CSS_GTK :: `
entry.nv-plain:focus-within { outline: none; border: none; box-shadow: none; background: none; }
`

linux_watch_window_size :: proc(wnd: ^GtkWidget) {
	g_signal_connect(wnd, "notify::default-width", rawptr(on_window_default_size), nil)
	g_signal_connect(wnd, "notify::default-height", rawptr(on_window_default_size), nil)
}

on_window_default_size :: proc "c" (wnd: ^GtkWidget, _: rawptr, _: gpointer) {
	context = g_linux.ctx
	w, h: i32
	gtk_window_get_default_size(wnd, &w, &h)
	window_size_notify(f64(w), f64(h))
}

linux_titlebar_install :: proc(wnd: ^GtkWidget) {
	gtk_window_set_titlebar(wnd, g_linux.header)
	g_signal_connect(wnd, "notify::fullscreened", rawptr(on_fullscreened), nil)
}

// The header bar moves into the content while the window is fullscreen and back after. The
// titlebar is never unset: gtk_window_set_titlebar(NULL) unmaps and maps the window again, so an
// empty box stands in (hidden like any fullscreen titlebar). A kiosk can't be closed from the bar.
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

} // when NV_GTK == 4
