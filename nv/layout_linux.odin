#+build linux:default
#+private
package nv

// Linux Layout backend: a holder (node_linux.odin) with the child; the core's layout calls on_layout.

_layout_init :: proc(h: ^Layout_State) {
	box := gx_holder_new()
	when NV_GTK != 3 {
		gtk_widget_set_overflow(box, .Hidden) // a child larger than the slot is clipped (GTK 3: the holder's clip)
	}
	gx_box_append(box, (^GtkWidget)(h.layout.child))
	h.root = View(box)
}
