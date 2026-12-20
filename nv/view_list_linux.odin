#+build linux:default
#+private
package nv

// Linux View_List holders: a holder (node_linux.odin) clipping its rows, as a Flex holds its
// children; a row taken out (or a Scroll's old child) leaves at once and its scope retires once
// idle: this may run inside one of its signals.

_holder_create :: proc() -> View {
	box := gx_holder_new()
	when NV_GTK != 3 {
		gtk_widget_set_overflow(box, .Hidden) // GTK 3: the holder's clip
	}
	return View(box)
}

_holder_add :: proc(holder, child: View) {
	gx_box_append((^GtkWidget)(holder), (^GtkWidget)(child))
}

_holder_remove :: proc(holder, child: View, scope: ^Scope) {
	o := (^GtkWidget)(child)
	linux_unfocus_within(o)
	g_object_ref(o)
	gx_box_remove((^GtkWidget)(holder), o)
	g_idle_add_full(GDK_PRIORITY_REDRAW, unref_widget_idle, o, nil)
	g_idle_add_full(GDK_PRIORITY_REDRAW, dialog_retire_idle, scope, nil)
}
