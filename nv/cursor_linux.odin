#+build linux:default
#+private
package nv

// GTK cursors by their CSS names: GTK 4 the area's own (gtk_widget_set_cursor_from_name), GTK 3 its
// GdkWindow's. The moves come from the motion controller (GTK 3: motion-notify-event) and the drag,
// the leave from the motion controller (GTK 3: leave-notify-event).

cursor_css_name :: proc "contextless" (c: Cursor) -> cstring {
	switch c {
	case .Default:       return nil
	case .Click:         return "pointer"
	case .Text:          return "text"
	case .Grab:          return "grab"
	case .Grabbing:      return "grabbing"
	case .Resize_Column: return "col-resize"
	case .Resize_Row:    return "row-resize"
	case .Forbidden:     return "not-allowed"
	}
	return nil
}

_canvas_cursor :: proc(h: ^Canvas_Handle, c: Cursor, over: bool) {
	area := (^GtkWidget)(h.view)
	name := cursor_css_name(c)
	when NV_GTK == 4 {
		gtk_widget_set_cursor_from_name(area, name)
	} else {
		win := gtk_widget_get_window(area)
		if win == nil do return
		cursor := name == nil ? nil : gdk_cursor_new_from_name(gdk_display_get_default(), name)
		gdk_window_set_cursor(win, cursor) // takes its own reference
		if cursor != nil do g_object_unref(cursor)
	}
}
