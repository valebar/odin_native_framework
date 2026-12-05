#+build linux:default
#+private
package nv

// GTK 4's window: the header bar is the titlebar, moved into the content while the window is
// fullscreen (notify::fullscreened) or a kiosk, and GTK 4 keeps the default size at the window's size as it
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

on_fullscreened :: proc "c" (wnd: ^GtkWidget, _: rawptr, _: gpointer) {
	context = g_linux.ctx
	linux_header_update(bool(gtk_window_is_fullscreen(wnd)))
}

// The header into the content or back into the titlebar (linux_header_update). The titlebar is
// never unset: gtk_window_set_titlebar(NULL) unmaps and maps the window again, so an empty box
// stands in (hidden like any fullscreen titlebar).
gx_header_move :: proc(header: ^GtkWidget, in_content: bool) {
	if in_content {
		gtk_window_set_titlebar(g_linux.window, gtk_box_new(.Horizontal, 0))
		gtk_box_prepend(g_linux.content, header)
	} else {
		gtk_box_remove(g_linux.content, header)
		gtk_window_set_titlebar(g_linux.window, header)
	}
	gtk_header_bar_set_show_title_buttons(header, gboolean(!in_content))
}

} // when NV_GTK == 4
