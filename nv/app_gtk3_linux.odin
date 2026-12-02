#+build linux:default
#+private
package nv

// GTK 3's window. A titlebar can't be replaced once the window is realized, and GTK 3 has no
// fullscreened property, so the titlebar is a holder box installed once with the header bar
// inside; window-state-event moves the header into the content while the window is fullscreen
// (GTK hides a fullscreen window's titlebar) and back after. GTK 3 doesn't keep the default size
// at the window's size, so the size comes from the window's size-allocate.

when NV_GTK == 3 {

// What GTK 3's default theme lacks or styles differently from GTK 4's.
NV_CSS_GTK :: `
.title-4 { font-weight: 700; font-size: 13pt; }
.nv-tabbar button:checked, .nv-tabbar button:hover { background-image: none; box-shadow: none; border-color: transparent; }
button.nv-fab, button.nv-fab:hover, button.nv-fab:active { border: none; -gtk-outline-radius: 28px; }
.nv-dialog { margin-top: 24px; margin-bottom: 24px; }
entry.nv-plain:focus { outline: none; border: none; box-shadow: none; background: none; }
`

linux_watch_window_size :: proc(wnd: ^GtkWidget) {
	g_signal_connect(wnd, "size-allocate", rawptr(on_window_size_allocate), nil)
}

// gtk_window_get_size is the content's size, without the client-side shadow.
on_window_size_allocate :: proc "c" (wnd: ^GtkWidget, _: ^GdkRectangle, _: gpointer) {
	context = g_linux.ctx
	w, h: i32
	gtk_window_get_size(wnd, &w, &h)
	window_size_notify(f64(w), f64(h))
}

linux_titlebar_install :: proc(wnd: ^GtkWidget) {
	holder := gx_box_new(.Vertical, 0)
	gtk_container_add(holder, g_linux.header)
	gtk_window_set_titlebar(wnd, holder)
	g_linux.titlebar = holder
	g_signal_connect(wnd, "window-state-event", rawptr(on_window_state), nil)
}

on_window_state :: proc "c" (wnd: ^GtkWidget, ev: ^GdkEventWindowState, _: gpointer) -> gboolean {
	context = g_linux.ctx
	if ev.changed_mask & GDK_WINDOW_STATE_FULLSCREEN == 0 do return false
	full := ev.new_window_state & GDK_WINDOW_STATE_FULLSCREEN != 0
	if full == g_linux.header_in_content do return false
	header := g_linux.header
	g_object_ref(header) // across the move: each parent drops its reference as it lets go
	if full {
		gtk_container_remove(g_linux.titlebar, header)
		gx_box_prepend(g_linux.content, header)
	} else {
		gtk_container_remove(g_linux.content, header)
		gtk_container_add(g_linux.titlebar, header)
	}
	gtk_header_bar_set_show_close_button(header, gboolean(!full)) // a kiosk can't be closed from the bar
	g_object_unref(header)
	g_linux.header_in_content = full
	return false
}

} // when NV_GTK == 3
