#+build linux:default
#+private
package nv

// Linux Scroll backend: a GtkScrolledWindow (no horizontal bar, nor a minimum width from the
// content) around a holder with the child, its size request the content's; GTK scrolls it with
// overlay scroll bars. GTK learns a new content height only at its next allocation, so an offset
// it can't take yet waits in h.wanted for a tick callback, which runs before the next frame's
// layout (setting it from inside the allocation would not move the child); GTK removes the
// callback with the widget. With on_refresh a touch-only drag gesture on the scrolled window
// (capture phase) follows a drag that began at the top; once it goes down past PULL_SLOP it claims
// the touch, so neither GTK's kinetic scrolling nor a row under the finger gets it, and pulls.
//
// The vadjustment's value-changed is scroll_scrolled (the signal doesn't recurse: a value the
// layout sets from inside it restarts it). With hdrag or barrier a "watch" drag gesture on the
// scrolled window (capture phase, mouse and touch), added after GTK's own, sees each press and
// move first: the barrier may claim the press at once, which keeps it from the rows; one that goes
// sideways past the slop asks hdrag, and taken claims the sequence, which cancels the row's press
// and denies GTK's kinetic drag. A touch is decided at GTK's drag threshold (PULL_SLOP), past
// which GTK 4's kinetic drag takes it. GTK 3's extras and hwheel: scroll_gtk3/4_linux.odin.

import "core:math"

@(private = "file") GTK_POLICY_AUTOMATIC :: i32(1)
@(private = "file") GTK_POLICY_EXTERNAL  :: i32(3)
@(private = "file") SCROLL_WAIT_TICKS    :: 30 // frames a wanted offset waits for its content
GTK_EVENT_SEQUENCE_CLAIMED :: i32(1)

// A Scroll's backend state, in its scope's arena.
Linux_Scroll :: struct {
	h:        ^Scroll_State,
	adj:      rawptr, // the vadjustment, referenced until the scope dies
	pressed:  bool,   // scroll_press follows the press
	swallow:  bool,   // the barrier took the press (GTK 3: and its replay)
	hover:    [2]f64, // GTK 4: the pointer over the scrolled window, while hovering (hwheel)
	hovering: bool,
}

_scroll_init :: proc(h: ^Scroll_State) {
	sw := gx_scrolled_window_new()
	gtk_scrolled_window_set_policy(sw, GTK_POLICY_EXTERNAL, GTK_POLICY_AUTOMATIC)
	content := gx_holder_new()
	gx_box_append(content, (^GtkWidget)(h.scroll.child))
	gx_scrolled_window_set_plain_child(sw, content)
	h.native = content
	h.root = View(sw)
	if h.scroll.on_refresh != nil {
		g := gx_drag_gesture(sw)
		gtk_event_controller_set_propagation_phase(g, .Capture)
		gtk_gesture_single_set_touch_only(g, true)
		g_signal_connect(g, "drag-begin", rawptr(on_pull_begin), h)
		g_signal_connect(g, "drag-update", rawptr(on_pull_update), h)
		g_signal_connect(g, "drag-end", rawptr(on_pull_end), h)
		g_signal_connect(g, "cancel", rawptr(on_pull_cancel), h)
	}
	s := scope_new_in(Linux_Scroll)
	s.h = h
	s.adj = g_object_ref(gtk_scrolled_window_get_vadjustment(sw))
	g_signal_connect(s.adj, "value-changed", rawptr(on_scroll_value_changed), h)
	scope_on_dispose(scroll_dispose, s)
	if h.scroll.hdrag != nil || h.scroll.barrier != nil {
		g := gx_drag_gesture(sw, "nv-watch")
		gtk_event_controller_set_propagation_phase(g, .Capture)
		g_signal_connect(g, "drag-begin", rawptr(on_watch_begin), s)
		g_signal_connect(g, "drag-update", rawptr(on_watch_update), s)
		g_signal_connect(g, "drag-end", rawptr(on_watch_end), s)
		g_signal_connect(g, "cancel", rawptr(on_watch_cancel), s)
		scroll_watch_child(s, gtk_widget_get_parent(content))
	}
	if h.scroll.hwheel != nil do scroll_hwheel_connect(s, sw)
}

// The adjustment outlives the scrolled window until here.
@(private = "file")
scroll_dispose :: proc(data: rawptr) {
	s := (^Linux_Scroll)(data)
	g_signal_handlers_disconnect_matched(s.adj, G_SIGNAL_MATCH_DATA, 0, 0, nil, nil, s.h)
	g_object_unref(s.adj)
}

// As a closed dialog's card: old keeps a reference until an idle (the swap may run in one of its
// signals), and its scope goes in an idle queued after that.
_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	_holder_remove(View(h.native), old, old_scope)
	_holder_add(View(h.native), h.scroll.child)
}

@(private = "file")
on_scroll_value_changed :: proc "c" (_: rawptr, h: ^Scroll_State) {
	context = g_main_ctx
	scroll_scrolled(h)
}

@(private = "file")
on_pull_begin :: proc "c" (g: ^GtkEventController, x, y: f64, h: ^Scroll_State) {
	context = g_main_ctx
	h.drag_top, h.drag_pull = _scroll_offset(h) <= 0, false
}

@(private = "file")
on_pull_update :: proc "c" (g: ^GtkEventController, dx, dy: f64, h: ^Scroll_State) {
	context = g_main_ctx
	if !h.drag_top do return
	if !h.drag_pull {
		if dy < 0 do h.drag_top = false // going up: GTK's scroll
		if h.press.taken do h.drag_top = false // hdrag's (GTK 3 doesn't deny us when it claims)
		if !h.drag_top || dy <= PULL_SLOP || _scroll_offset(h) > 0 do return
		h.drag_pull = true
		gtk_gesture_set_state(g, GTK_EVENT_SEQUENCE_CLAIMED)
	}
	scroll_pull_notify(h, .Move, dy)
}

@(private = "file")
on_pull_end :: proc "c" (g: ^GtkEventController, dx, dy: f64, h: ^Scroll_State) {
	context = g_main_ctx
	if h.drag_pull do scroll_pull_notify(h, .Up, dy)
	h.drag_top, h.drag_pull = false, false
}

@(private = "file")
on_pull_cancel :: proc "c" (g: ^GtkEventController, sequence: rawptr, h: ^Scroll_State) {
	context = g_main_ctx
	if h.drag_pull do scroll_pull_notify(h, .Cancel, 0)
	h.drag_top, h.drag_pull = false, false
}

// A primary press on the content (not a scroll bar): the barrier's, else watched for hdrag (one
// the barrier swallowed isn't).
@(private = "file")
on_watch_begin :: proc "c" (g: ^GtkEventController, x, y: f64, s: ^Linux_Scroll) {
	context = g_main_ctx
	s.pressed, s.swallow = false, false
	child := gtk_widget_get_parent((^GtkWidget)(s.h.native))
	t := gx_press_target(g, x, y)
	if t == nil || (t != child && !bool(gtk_widget_is_ancestor(t, child))) do return
	switch scroll_press(s.h, .Down, x, y) {
	case .Swallow:
		s.swallow = true
		gtk_gesture_set_state(g, GTK_EVENT_SEQUENCE_CLAIMED)
	case .Watch:
		s.pressed = true
	case .Pass, .Take, .Held:
	}
}

@(private = "file")
on_watch_update :: proc "c" (g: ^GtkEventController, dx, dy: f64, s: ^Linux_Scroll) {
	context = g_main_ctx
	if !s.pressed do return
	sx, sy: f64
	gtk_gesture_drag_get_start_point(g, &sx, &sy)
	slop := gtk_gesture_single_get_current_sequence(g) != nil ? PULL_SLOP : SCROLL_HDRAG_SLOP // a touch's
	switch scroll_press(s.h, .Move, sx + dx, sy + dy, slop = slop) {
	case .Pass:
		s.pressed = false
	case .Take:
		gtk_gesture_set_state(g, GTK_EVENT_SEQUENCE_CLAIMED)
	case .Watch, .Held, .Swallow:
	}
}

// Also after a cancel (reported there) or a denial.
@(private = "file")
on_watch_end :: proc "c" (g: ^GtkEventController, dx, dy: f64, s: ^Linux_Scroll) {
	context = g_main_ctx
	if s.pressed do scroll_press(s.h, .Up, 0, 0)
	s.pressed = false
}

@(private = "file")
on_watch_cancel :: proc "c" (g: ^GtkEventController, sequence: rawptr, s: ^Linux_Scroll) {
	context = g_main_ctx
	if s.pressed do scroll_press(s.h, .Cancel, 0, 0)
	s.pressed = false
}

_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	sw := (^GtkWidget)(h.root)
	if .Content in parts {
		snap :: proc(v: f64) -> i32 { return i32(math.ceil(v - 1e-6)) }
		gx_scrolled_content_size((^GtkWidget)(h.native), snap(h.content.x), snap(h.content.y))
	}
	if .Offset not_in parts do return
	waiting := h.wanted != nil
	h.wanted, h.waits = h.offset, 0
	if scroll_take_wanted(h) || waiting do return
	gtk_widget_add_tick_callback(sw, rawptr(scroll_tick), h, nil)
}

// An offset waiting for GTK's range counts, as Android's: a View_List lays out against it.
_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	if want, waiting := h.wanted.?; waiting do return want
	return gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment((^GtkWidget)(h.root)))
}

_scroll_bar_width :: proc() -> f64 { return 0 } // overlay scrolling

// Sets the wanted offset; true once the adjustment's range holds it. Its value-changed may lay out
// and want another offset, which that _scroll_update took or left waiting.
@(private = "file")
scroll_take_wanted :: proc "contextless" (h: ^Scroll_State) -> bool {
	want := h.wanted.? or_return
	adj := gtk_scrolled_window_get_vadjustment((^GtkWidget)(h.root))
	gtk_adjustment_set_value(adj, want)
	now, waiting := h.wanted.?
	if !waiting || now != want do return !waiting
	if gtk_adjustment_get_upper(adj) - gtk_adjustment_get_page_size(adj) < want - 0.5 do return false
	h.wanted = nil
	return true
}

// G_SOURCE_CONTINUE until the offset is taken, or after SCROLL_WAIT_TICKS frames.
@(private = "file")
scroll_tick :: proc "c" (w: ^GtkWidget, clock: rawptr, h: ^Scroll_State) -> gboolean {
	if h.wanted == nil do return false // taken at once by a later scroll_to
	h.waits += 1
	if scroll_take_wanted(h) do return false
	if h.waits < SCROLL_WAIT_TICKS do return true
	h.wanted = nil
	return false
}
