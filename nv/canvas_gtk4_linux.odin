#+build linux:default
#+private
package nv

// GTK 4's side of the canvas (canvas_linux.odin): the drawing area's draw func and the event
// controllers, which the widget owns.

when NV_GTK == 4 {

canvas_area_new :: proc(h: ^Canvas_Handle) -> ^GtkWidget {
	area := gtk_drawing_area_new()
	gtk_drawing_area_set_draw_func(area, rawptr(on_canvas_draw), h, nil)
	return area
}

// The drag (pointer) and scroll (wheel) controllers, for the cairo and the GL canvas.
canvas_add_controllers :: proc(h: ^Canvas_Handle, area: ^GtkWidget) {
	drag := gtk_gesture_drag_new()
	g_signal_connect(drag, "drag-begin", rawptr(on_canvas_drag_begin), h)
	g_signal_connect(drag, "drag-update", rawptr(on_canvas_drag_update), h)
	g_signal_connect(drag, "drag-end", rawptr(on_canvas_drag_end), h)
	gtk_widget_add_controller(area, drag) // takes ownership

	scroll := gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES)
	g_signal_connect(scroll, "scroll", rawptr(on_canvas_scroll), h)
	gtk_widget_add_controller(area, scroll)

	// Where the pointer hovers, for on_scroll's source and the cursor.
	motion := gtk_event_controller_motion_new()
	g_signal_connect(motion, "motion", rawptr(on_canvas_motion), h)
	g_signal_connect(motion, "leave", rawptr(on_canvas_leave), h)
	gtk_widget_add_controller(area, motion)

	// Two fingers' or a touchpad's pinch: the zoom and the rotation, grouped so both run, as one
	// pinch (canvas_pinch_part).
	if h.canvas.on_scale != nil {
		zoom := gtk_gesture_zoom_new()
		g_signal_connect(zoom, "begin", rawptr(on_canvas_zoom_begin), h)
		g_signal_connect(zoom, "scale-changed", rawptr(on_canvas_zoom_changed), h)
		g_signal_connect(zoom, "end", rawptr(on_canvas_zoom_end), h)
		gtk_widget_add_controller(area, zoom)
		turn := gtk_gesture_rotate_new()
		g_signal_connect(turn, "begin", rawptr(on_canvas_turn_begin), h)
		g_signal_connect(turn, "angle-changed", rawptr(on_canvas_turn_changed), h)
		g_signal_connect(turn, "end", rawptr(on_canvas_turn_end), h)
		gtk_widget_add_controller(area, turn)
		gtk_gesture_group(zoom, turn)
	}

	canvas_tooltips_connect(h, area)

	// Keys while focused (canvas_focus or a press: on_canvas_drag_begin).
	if h.canvas.on_key != nil {
		gtk_widget_set_focusable(area, true)
		keys := gtk_event_controller_key_new()
		g_signal_connect(keys, "key-pressed", rawptr(on_canvas_key_pressed), h)
		g_signal_connect(keys, "key-released", rawptr(on_canvas_key_released), h)
		gtk_widget_add_controller(area, keys)
		focus := gtk_event_controller_focus_new()
		g_signal_connect(focus, "leave", rawptr(on_canvas_focus_leave), h)
		gtk_widget_add_controller(area, focus)
	}
}

on_canvas_key_pressed :: proc "c" (_: ^GtkEventController, keyval, _: u32, state: u32, user: gpointer) -> gboolean {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	k, ok := canvas_keyval(keyval)
	return gboolean(ok && canvas_key_notify(h, k, true, canvas_mod_bits(state)))
}

on_canvas_key_released :: proc "c" (_: ^GtkEventController, keyval, _: u32, state: u32, user: gpointer) {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	if k, ok := canvas_keyval(keyval); ok do canvas_key_notify(h, k, false, canvas_mod_bits(state))
}

on_canvas_focus_leave :: proc "c" (_: ^GtkEventController, user: gpointer) {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	canvas_key_blur(h)
}

on_canvas_draw :: proc "c" (_: ^GtkWidget, cr: ^cairo_t, width, height: i32, user: gpointer) {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	c := (^Linux_Canvas)(h.extra)
	c.drawing = true
	defer c.drawing = false
	canvas_draw_notify(h, cr, f64(width), f64(height))
}

// GdkModifierType: Shift, Control, Alt, Super / Meta.
canvas_mods :: proc "c" (c: ^GtkEventController) -> Modifiers {
	return canvas_mod_bits(gtk_event_controller_get_current_event_state(c))
}

canvas_mod_bits :: proc "contextless" (f: u32) -> Modifiers {
	m: Modifiers
	if f & (1 << 0) != 0 do m += {.Shift}
	if f & (1 << 2) != 0 do m += {.Ctrl}
	if f & (1 << 3) != 0 do m += {.Alt}
	if f & (1 << 26 | 1 << 28) != 0 do m += {.Cmd}
	return m
}

on_canvas_motion :: proc "c" (_: ^GtkEventController, x, y: f64, user: gpointer) {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	c := (^Linux_Canvas)(h.extra)
	c.hover, c.hovering = {x, y}, true
	canvas_cursor_notify(h, x, y)
}

on_canvas_leave :: proc "c" (_: ^GtkEventController, user: gpointer) {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	(^Linux_Canvas)(h.extra).hovering = false
	canvas_cursor_notify(h, 0, 0, inside = false)
}

// Wheel deltas come in notches, a touchpad's (GDK_SCROLL_UNIT_SURFACE) in pixels; both are
// positive towards the bottom / right, like on_scroll.
on_canvas_scroll :: proc "c" (c: ^GtkEventController, dx, dy: f64, user: gpointer) -> gboolean {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	if h.canvas.on_scroll == nil do return false
	wheel := gtk_event_controller_scroll_get_unit(c) == GDK_SCROLL_UNIT_WHEEL
	k := wheel ? f64(SCROLL_LINE) : 1
	lc := (^Linux_Canvas)(h.extra)
	canvas_scroll_notify(h, dx * k, dy * k, {lc.hover.x, lc.hover.y, lc.hovering, !wheel}, canvas_mods(c))
	return true
}

} // when NV_GTK == 4
