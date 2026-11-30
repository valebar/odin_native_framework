#+build linux:default
#+private
package nv

// Linux Layout backend (GTK 3): an NvLayout (gtk3_linux.odin), a GtkBin whose size_allocate reports
// the size first, then measures and allocates the child, so what the app changed in on_layout is
// in this frame. It asks for no minimum of its own: it takes the size it is given, and the child
// is clipped if it still needs more.

when NV_GTK == 3 {

_layout_init :: proc(h: ^Layout_Handle) {
	box := (^GtkWidget)(g_object_new(nv_layout_type(), nil))
	gtk_widget_show(box)
	gtk_widget_set_hexpand(box, false)
	gtk_widget_set_vexpand(box, false)
	g_object_set_data(box, "nv-layout", h)
	child := (^GtkWidget)(h.layout.child)
	gtk_widget_set_hexpand(child, true)
	gtk_widget_set_vexpand(child, true)
	gtk_container_add(box, child)
	h.root = View(box)
}

} // when NV_GTK == 3
