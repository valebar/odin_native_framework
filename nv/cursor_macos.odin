#+build darwin:default
#+private
package nv

// macOS cursors: NVCanvasView's tracking area (entered / exited, moved, cursor update, in the key
// window, over its visible rect) and its mouseDown: / Dragged: / Up: report the mouse; a change sets
// the NSCursor, and cursorUpdate:, AppKit's ask whenever it would reset the cursor over the view,
// sets it again. Tracking areas ignore what covers them, so only the view hitTest: finds counts.
// Without NSTrackingEnabledDuringMouseDrag a drag's exit waits for the button's release.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

// NSTrackingMouseEnteredAndExited | MouseMoved | CursorUpdate | ActiveInKeyWindow | InVisibleRect.
CANVAS_TRACKING :: NS.UInteger(0x01 | 0x02 | 0x04 | 0x20 | 0x200)

canvas_cursor_track :: proc(view: ^NS.Object) {
	area := send(^NS.Object, objc_class_object("NSTrackingArea"), "alloc")
	area = send(^NS.Object, area, "initWithRect:options:owner:userInfo:", NS.Rect{}, CANVAS_TRACKING, view, NS.id(nil))
	send(nil, view, "addTrackingArea:", area) // the view keeps it; it doesn't keep its owner
	send(nil, area, "release")
}

ns_cursor :: proc "c" (c: Cursor) -> ^NS.Object {
	cls := objc_class_object("NSCursor")
	switch c {
	case .Default:   return send(^NS.Object, cls, "arrowCursor")
	case .Click:     return send(^NS.Object, cls, "pointingHandCursor")
	case .Text:      return send(^NS.Object, cls, "IBeamCursor")
	case .Grab:      return send(^NS.Object, cls, "openHandCursor")
	case .Grabbing:  return send(^NS.Object, cls, "closedHandCursor")
	case .Forbidden: return send(^NS.Object, cls, "operationNotAllowedCursor")
	case .Resize_Column:
		if send(NS.BOOL, cls, "respondsToSelector:", intrinsics.objc_find_selector("columnResizeCursor")) do return send(^NS.Object, cls, "columnResizeCursor") // macOS 15
		return send(^NS.Object, cls, "resizeLeftRightCursor")
	case .Resize_Row:
		if send(NS.BOOL, cls, "respondsToSelector:", intrinsics.objc_find_selector("rowResizeCursor")) do return send(^NS.Object, cls, "rowResizeCursor")
		return send(^NS.Object, cls, "resizeUpDownCursor")
	}
	return send(^NS.Object, cls, "arrowCursor")
}

// Left (over false): the arrow, so nothing stays stuck over a view without a cursor of its own; the
// next view's cursorUpdate: comes after the exit.
// A stale hover (the window resigned key, which sends no exit) sets nothing.
_canvas_cursor :: proc(h: ^Canvas_Handle, c: Cursor, over: bool) {
	if over && !canvas_cursor_live((^NS.Object)(h.view)) do return
	send(nil, ns_cursor(c), "set")
}

// The mouse is over the view in the key window now, or a button is held (a drag).
canvas_cursor_live :: proc(view: ^NS.Object) -> bool {
	window := send(^NS.Object, view, "window")
	if window == nil || !bool(send(NS.BOOL, window, "isKeyWindow")) do return false
	if send(NS.UInteger, objc_class_object("NSEvent"), "pressedMouseButtons") != 0 do return true
	return canvas_view_at(view, window, send(NS.Point, window, "mouseLocationOutsideOfEventStream"))
}

// Whether the canvas is the view on top at the event's point.
canvas_cursor_on_top :: proc "c" (self: NS.id, event: NS.id) -> bool {
	view := (^NS.Object)(self)
	window := send(^NS.Object, view, "window")
	if window == nil do return false
	return canvas_view_at(view, window, send(NS.Point, (^NS.Object)(event), "locationInWindow"))
}

// Whether hitTest: finds view at p (window points).
canvas_view_at :: proc "c" (view, window: ^NS.Object, p: NS.Point) -> bool {
	root := send(^NS.Object, window, "contentView")
	if root == nil do return false
	if frame := send(^NS.Object, root, "superview"); frame != nil do root = frame
	// hitTest: takes its superview's points: the window's for the top view.
	return send(^NS.Object, root, "hitTest:", p) == view
}

// The mouse at the event; `held`: a drag, which keeps the canvas wherever it goes.
canvas_cursor_event :: proc "c" (self: NS.id, event: NS.id, held := false) {
	h := objc_handle(self, Canvas_Handle)
	context = h.ctx
	p := canvas_location(self, event)
	canvas_cursor_notify(h, f64(p.x), f64(p.y), held || canvas_cursor_on_top(self, event))
}

canvas_mouse_moved :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) { canvas_cursor_event(self, e) }

canvas_mouse_exited :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Canvas_Handle)
	context = h.ctx
	canvas_cursor_notify(h, 0, 0, inside = false)
}

canvas_cursor_update :: proc "c" (self: NS.id, cmd: NS.SEL, event: NS.id) {
	h := objc_handle(self, Canvas_Handle)
	context = h.ctx
	canvas_cursor_event(self, event)
	if g_cursor.h == h {
		send(nil, ns_cursor(g_cursor.now), "set")
		return
	}
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(canvas_class)}
	(proc "c" (^OBJC.objc_super, NS.SEL, NS.id))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, event)
}

// A view hidden with the hovered canvas in it: AppKit sends that canvas no exit.
cursor_view_hidden :: proc(v: View) {
	h := g_cursor.h
	if h != nil && bool(send(NS.BOOL, (^NS.Object)(h.view), "isDescendantOf:", (^NS.Object)(v))) do cursor_leave()
}
