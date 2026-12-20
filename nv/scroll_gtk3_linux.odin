#+build linux:default
#+private
package nv

// GTK 3's side of the Scroll (scroll_linux.odin). The layout's windows select the mouse's press,
// release and motion, else a press on a windowless row goes to the toplevel, past the watch. The
// kinetic drag takes a touch press at once and replays it to the layout once the touch lifts
// without dragging (or holds): with a barrier a capture gesture there claims the replay of a press
// the barrier swallowed. hwheel is the scrolled window's "scroll-event", as the canvas's wheel.

when NV_GTK == 3 {

scroll_watch_child :: proc(s: ^Linux_Scroll, layout: ^GtkWidget) {
	gtk_widget_add_events(layout, GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK | GDK_BUTTON_MOTION_MASK)
	if s.h.scroll.barrier == nil do return
	g := gx_drag_gesture(layout, "nv-replay")
	gtk_event_controller_set_propagation_phase(g, .Capture)
	g_signal_connect(g, "drag-begin", rawptr(on_replay_begin), s)
}

@(private = "file")
on_replay_begin :: proc "c" (g: ^GtkEventController, _, _: f64, s: ^Linux_Scroll) {
	if !s.swallow do return
	s.swallow = false
	gtk_gesture_set_state(g, GTK_EVENT_SEQUENCE_CLAIMED)
}

scroll_hwheel_connect :: proc(s: ^Linux_Scroll, sw: ^GtkWidget) {
	g_signal_connect(sw, "scroll-event", rawptr(on_scroll_hwheel), s)
}

// Sideways only, in the canvas's units and sign (gtk3_scroll_deltas); the point from the root
// coordinates, as the event's window may be a row's.
@(private = "file")
on_scroll_hwheel :: proc "c" (sw: ^GtkWidget, ev: ^GdkEvent, s: ^Linux_Scroll) -> gboolean {
	context = g_main_ctx
	dx, dy, _, ok := gtk3_scroll_deltas(ev)
	if !ok || abs(dx) <= abs(dy) do return false
	rx, ry: f64
	ox, oy: i32
	if !gdk_event_get_root_coords(ev, &rx, &ry) do return false
	gdk_window_get_origin(gtk_widget_get_window(sw), &ox, &oy)
	return gboolean(scroll_hwheel_notify(s.h, rx - f64(ox), ry - f64(oy), dx))
}

} // when NV_GTK == 3
