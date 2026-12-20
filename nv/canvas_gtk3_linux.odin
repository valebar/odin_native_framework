#+build linux:default
#+private
package nv

// GTK 3's side of the canvas (canvas_linux.odin): the drawing area's "draw" signal, and gestures
// made for the widget, which doesn't own them (Linux_Canvas.gestures keeps them until the scope
// dies). The wheel is the widget's "scroll-event", which carries the pointer's position and can
// stop the event, unlike GTK 3's scroll controller.

when NV_GTK == 3 {

canvas_area_new :: proc(h: ^Canvas_State) -> ^GtkWidget {
	area := gtk_drawing_area_new()
	gtk_widget_show(area)
	g_signal_connect(area, "draw", rawptr(on_canvas_draw), h)
	return area
}

// The drag (pointer), the wheel and a pinch, for the cairo and the GL canvas.
canvas_add_controllers :: proc(h: ^Canvas_State, area: ^GtkWidget) {
	c := (^Linux_Canvas)(h.extra)
	events := GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK | GDK_BUTTON_MOTION_MASK | GDK_POINTER_MOTION_MASK | GDK_LEAVE_NOTIFY_MASK | GDK_SCROLL_MASK | GDK_SMOOTH_SCROLL_MASK | GDK_TOUCH_MASK
	if h.canvas.on_scale != nil do events |= GDK_TOUCHPAD_GESTURE_MASK
	if h.canvas.on_key != nil do events |= GDK_KEY_PRESS_MASK | GDK_KEY_RELEASE_MASK | GDK_FOCUS_CHANGE_MASK
	gtk_widget_add_events(area, events)

	drag := gtk_gesture_drag_new(area)
	g_signal_connect(drag, "drag-begin", rawptr(on_canvas_drag_begin), h)
	g_signal_connect(drag, "drag-update", rawptr(on_canvas_drag_update), h)
	g_signal_connect(drag, "drag-end", rawptr(on_canvas_drag_end), h)
	c.gestures[0] = drag

	g_signal_connect(area, "scroll-event", rawptr(on_canvas_scroll), h)

	// The mouse, for the cursor.
	g_signal_connect(area, "motion-notify-event", rawptr(on_canvas_motion), h)
	g_signal_connect(area, "leave-notify-event", rawptr(on_canvas_leave), h)

	// Two fingers' or a touchpad's pinch: the zoom and the rotation, grouped so both run, as one
	// pinch (canvas_pinch_part).
	if h.canvas.on_scale != nil {
		zoom := gtk_gesture_zoom_new(area)
		g_signal_connect(zoom, "begin", rawptr(on_canvas_zoom_begin), h)
		g_signal_connect(zoom, "scale-changed", rawptr(on_canvas_zoom_changed), h)
		g_signal_connect(zoom, "end", rawptr(on_canvas_zoom_end), h)
		turn := gtk_gesture_rotate_new(area)
		g_signal_connect(turn, "begin", rawptr(on_canvas_turn_begin), h)
		g_signal_connect(turn, "angle-changed", rawptr(on_canvas_turn_changed), h)
		g_signal_connect(turn, "end", rawptr(on_canvas_turn_end), h)
		gtk_gesture_group(zoom, turn)
		c.gestures[1], c.gestures[2] = zoom, turn
	}

	canvas_tooltips_connect(h, area)

	// Keys while focused (canvas_focus or a press: on_canvas_drag_begin).
	if h.canvas.on_key != nil {
		gtk_widget_set_can_focus(area, true)
		g_signal_connect(area, "key-press-event", rawptr(on_canvas_key_event), h)
		g_signal_connect(area, "key-release-event", rawptr(on_canvas_key_event), h)
		g_signal_connect(area, "focus-out-event", rawptr(on_canvas_focus_out), h)
	}
}

// GDK_KEY_PRESS 8, GDK_KEY_RELEASE 9.
on_canvas_key_event :: proc "c" (_: ^GtkWidget, ev: ^GdkEvent, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	keyval, state: u32
	if !gdk_event_get_keyval(ev, &keyval) do return false
	k, ok := canvas_keyval(keyval)
	if !ok do return false
	gdk_event_get_state(ev, &state)
	return gboolean(canvas_key_notify(h, k, gdk_event_get_event_type(ev) == 8, canvas_mod_bits(state)))
}

on_canvas_focus_out :: proc "c" (_: ^GtkWidget, _: ^GdkEvent, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	canvas_key_blur(h)
	return false
}

on_canvas_draw :: proc "c" (area: ^GtkWidget, cr: ^cairo_t, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	c := (^Linux_Canvas)(h.extra)
	c.drawing = true
	defer c.drawing = false
	canvas_draw_notify(h, cr, f64(gtk_widget_get_allocated_width(area)), f64(gtk_widget_get_allocated_height(area)))
	return false
}

// GdkModifierType: Shift, Control, Alt, Super / Meta, of the event being handled.
canvas_mods :: proc "c" (_: ^GtkEventController) -> Modifiers {
	f: u32
	gtk_get_current_event_state(&f)
	return canvas_mod_bits(f)
}

canvas_mod_bits :: proc "contextless" (f: u32) -> Modifiers {
	m: Modifiers
	if f & (1 << 0) != 0 do m += {.Shift}
	if f & (1 << 2) != 0 do m += {.Ctrl}
	if f & (1 << 3) != 0 do m += {.Alt}
	if f & (1 << 26 | 1 << 28) != 0 do m += {.Cmd}
	return m
}

on_canvas_motion :: proc "c" (_: ^GtkWidget, ev: ^GdkEvent, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	x, y: f64
	gdk_event_get_coords(ev, &x, &y)
	canvas_cursor_notify(h, x, y)
	return false
}

on_canvas_leave :: proc "c" (_: ^GtkWidget, _: ^GdkEvent, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	canvas_cursor_notify(h, 0, 0, inside = false)
	return false
}

// A "scroll-event"'s deltas in on_scroll's units: smooth deltas, else one notch per discrete
// event; positive towards the bottom / right. A touchpad's (or a trackpoint's) are pixels: GTK 3's
// Wayland backend divides what the compositor sends by 10, so they are multiplied back to GTK 4's
// surface units; on X11 every smooth delta counts in notches, as GTK 4 reports there.
gtk3_scroll_deltas :: proc(ev: ^GdkEvent) -> (dx, dy: f64, precise, ok: bool) {
	smooth := bool(gdk_event_get_scroll_deltas(ev, &dx, &dy))
	if !smooth {
		dir: i32
		if !gdk_event_get_scroll_direction(ev, &dir) do return
		switch dir {
		case 0: dy = -1 // up
		case 1: dy = 1  // down
		case 2: dx = -1 // left
		case 3: dx = 1  // right
		case:   return
		}
	}
	if smooth && gx_is_wayland() {
		if dev := gdk_event_get_source_device(ev); dev != nil {
			src := gdk_device_get_source(dev)
			precise = src == GDK_SOURCE_TOUCHPAD || src == GDK_SOURCE_TRACKPOINT
		}
	}
	k := precise ? 10 : f64(SCROLL_LINE)
	return dx * k, dy * k, precise, true
}

on_canvas_scroll :: proc "c" (_: ^GtkWidget, ev: ^GdkEvent, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	if h.canvas.on_scroll == nil do return false
	dx, dy, precise, ok := gtk3_scroll_deltas(ev)
	if !ok do return false
	x, y: f64
	gdk_event_get_coords(ev, &x, &y) // the area has its own window: widget coordinates
	state: u32
	gdk_event_get_state(ev, &state)
	canvas_scroll_notify(h, dx, dy, {x, y, true, precise}, canvas_mod_bits(state))
	return true
}

} // when NV_GTK == 3
