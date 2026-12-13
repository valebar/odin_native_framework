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

import "core:math"

@(private = "file") GTK_POLICY_AUTOMATIC :: i32(1)
@(private = "file") GTK_POLICY_EXTERNAL  :: i32(3)
@(private = "file") SCROLL_WAIT_TICKS    :: 30 // frames a wanted offset waits for its content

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
}

// As a closed dialog's card: old keeps a reference until an idle (the swap may run in one of its
// signals), and its scope goes in an idle queued after that.
_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	o := (^GtkWidget)(old)
	if f := gx_window_get_focus(g_linux.window); f != nil && (f == o || gtk_widget_is_ancestor(f, o)) {
		gdk_display_sync(gdk_display_get_default()) // see _dialog_close
		gx_window_set_focus(g_linux.window, nil)
	}
	g_object_ref(o)
	gx_box_remove((^GtkWidget)(h.native), o)
	gx_box_append((^GtkWidget)(h.native), (^GtkWidget)(h.scroll.child))
	g_idle_add_full(GDK_PRIORITY_REDRAW, unref_widget_idle, o, nil)
	g_idle_add_full(GDK_PRIORITY_REDRAW, dialog_retire_idle, old_scope, nil)
}

@(private = "file") GTK_EVENT_SEQUENCE_CLAIMED :: i32(1)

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
		if dy <= PULL_SLOP || _scroll_offset(h) > 0 do return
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

_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	return gtk_adjustment_get_value(gtk_scrolled_window_get_vadjustment((^GtkWidget)(h.root)))
}

_scroll_bar_width :: proc() -> f64 { return 0 } // overlay scrolling

// Sets the wanted offset; true once the adjustment's range holds it.
@(private = "file")
scroll_take_wanted :: proc "contextless" (h: ^Scroll_State) -> bool {
	want := h.wanted.? or_return
	adj := gtk_scrolled_window_get_vadjustment((^GtkWidget)(h.root))
	gtk_adjustment_set_value(adj, want)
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
