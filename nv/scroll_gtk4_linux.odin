#+build linux:default
#+private
package nv

// GTK 4's side of the Scroll (scroll_linux.odin): hwheel is a scroll controller on the scrolled
// window in the capture phase, ahead of its own (which scrolls in the capture phase during a
// smooth scroll), at the point a motion controller follows, as the canvas's.

when NV_GTK == 4 {

// Nothing: GTK 4 delivers the mouse to any widget and replays no press.
scroll_watch_child :: proc(s: ^Linux_Scroll, child: ^GtkWidget) {}

scroll_hwheel_connect :: proc(s: ^Linux_Scroll, sw: ^GtkWidget) {
	wheel := gtk_event_controller_scroll_new(GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES)
	gtk_event_controller_set_propagation_phase(wheel, .Capture)
	g_signal_connect(wheel, "scroll", rawptr(on_scroll_hwheel), s)
	gtk_widget_add_controller(sw, wheel)
	motion := gtk_event_controller_motion_new()
	gtk_event_controller_set_propagation_phase(motion, .Capture)
	g_signal_connect(motion, "enter", rawptr(on_scroll_hover), s)
	g_signal_connect(motion, "motion", rawptr(on_scroll_hover), s)
	g_signal_connect(motion, "leave", rawptr(on_scroll_leave), s)
	gtk_widget_add_controller(sw, motion)
}

@(private = "file")
on_scroll_hover :: proc "c" (_: ^GtkEventController, x, y: f64, s: ^Linux_Scroll) {
	s.hover, s.hovering = {x, y}, true
}

@(private = "file")
on_scroll_leave :: proc "c" (_: ^GtkEventController, s: ^Linux_Scroll) {
	s.hovering = false
}

// Sideways only, in the canvas's units and sign (on_canvas_scroll).
@(private = "file")
on_scroll_hwheel :: proc "c" (c: ^GtkEventController, dx, dy: f64, s: ^Linux_Scroll) -> gboolean {
	context = g_main_ctx
	if abs(dx) <= abs(dy) || !s.hovering do return false
	k := gtk_event_controller_scroll_get_unit(c) == GDK_SCROLL_UNIT_WHEEL ? f64(SCROLL_LINE) : 1
	return gboolean(scroll_hwheel_notify(s.h, s.hover.x, s.hover.y, dx * k))
}

} // when NV_GTK == 4
