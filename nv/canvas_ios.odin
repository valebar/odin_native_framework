#+build darwin:ios
#+private
package nv

// iOS canvas backend: a UIView subclass, NVCanvasView, registered at runtime. It draws in
// drawRect: through cg.odin and reports a single touch: the first one down (with on_scale the view
// takes several, and a UIPinchGestureRecognizer with a UIRotationGestureRecognizer beside it, both
// at once through canvas_pinch_part, report the pinch, leaving the touches to the view).
// There is no wheel: on_scroll is never called, and a list drags through on_pointer. With on_key
// it can become the first responder (a touch, canvas_focus) and reports a hardware keyboard's
// presses; the ones on_key leaves go to super.

import "base:intrinsics"
import "core:math"
import NS "core:sys/darwin/Foundation"

@(private) canvas_class: NS.Class

@(private)
_canvas_init :: proc(h: ^Canvas_State) {
	cls := objc_class(&canvas_class, "NVCanvasView", "UIView", {
		{"drawRect:", auto_cast canvas_draw_rect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"},
		{"nvFrame:", auto_cast canvas_link_frame, "v@:@"},
		{"touchesBegan:withEvent:", auto_cast canvas_touches_began, "v@:@@"},
		{"touchesMoved:withEvent:", auto_cast canvas_touches_moved, "v@:@@"},
		{"touchesEnded:withEvent:", auto_cast canvas_touches_ended, "v@:@@"},
		{"touchesCancelled:withEvent:", auto_cast canvas_touches_cancelled, "v@:@@"},
		{"nvPinch:", auto_cast canvas_pinch, "v@:@"},
		{"nvRotate:", auto_cast canvas_rotation, "v@:@"},
		{"gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:", auto_cast canvas_simultaneous, "B@:@@"},
		{"canBecomeFirstResponder", auto_cast canvas_can_become_first_responder, "B@:"},
		{"resignFirstResponder", auto_cast canvas_resign_first_responder, "B@:"},
		{"pressesBegan:withEvent:", auto_cast canvas_presses_began, "v@:@@"},
		{"pressesEnded:withEvent:", auto_cast canvas_presses_ended, "v@:@@"},
		{"pressesCancelled:withEvent:", auto_cast canvas_presses_ended, "v@:@@"},
		{"didMoveToWindow", auto_cast canvas_moved_to_window, "v@:"},
	}, {"UIGestureRecognizerDelegate"})
	obj := objc_alloc_with_handle(cls, h)
	view := objc_own(send(^UI_View, (^UI_View)(obj), "initWithFrame:", NS.Rect{}))
	send(nil, view, "setContentMode:", UI_VIEW_CONTENT_MODE_REDRAW) // redraw on resize instead of stretching
	// Transparent like the other backends: an opaque UIView is not cleared before drawRect:, so
	// undrawn pixels show black or the previous frame instead of what is behind it.
	send(nil, view, "setOpaque:", NS.BOOL(false))
	if canvas_passive(h.canvas) do send(nil, view, "setUserInteractionEnabled:", NS.BOOL(false)) // touches go to what is under it
	// CG queues the draw calls and rasterizes them off the main thread, instead of on it after drawRect:.
	send(nil, send(^NS.Object, view, "layer"), "setDrawsAsynchronously:", NS.BOOL(true))

	h.root = View(view)
	h.view = view
	apple_canvas_init(h)
	if h.canvas.metal do canvas_metal_init(h, view)
	if h.canvas.on_scale != nil {
		send(nil, view, "setMultipleTouchEnabled:", NS.BOOL(true))
		pinch := send(^NS.Object, objc_class_object("UIPinchGestureRecognizer"), "alloc")
		pinch = send(^NS.Object, pinch, "initWithTarget:action:", (^NS.Object)(view), intrinsics.objc_find_selector("nvPinch:"))
		send(nil, pinch, "setCancelsTouchesInView:", NS.BOOL(false))
		send(nil, pinch, "setDelegate:", view)
		send(nil, view, "addGestureRecognizer:", pinch)
		pinch->release() // the view owns it
		turn := send(^NS.Object, objc_class_object("UIRotationGestureRecognizer"), "alloc")
		turn = send(^NS.Object, turn, "initWithTarget:action:", (^NS.Object)(view), intrinsics.objc_find_selector("nvRotate:"))
		send(nil, turn, "setCancelsTouchesInView:", NS.BOOL(false))
		send(nil, turn, "setDelegate:", view)
		send(nil, view, "addGestureRecognizer:", turn)
		turn->release()
	}
}

@(private)
_canvas_redraw :: proc(h: ^Canvas_State) {
	if apple_canvas_park_redraw(h) do return
	send(nil, (^UI_View)(h.view), "setNeedsDisplay")
}

// A redraw asked for inside on_draw waits for the next frame of a CADisplayLink, which also asks
// a ProMotion display for 120 Hz (UIKit alone commits at 60). The run loop owns the link until
// apple_canvas_dispose invalidates it.
@(private)
canvas_link_resume :: proc "c" (h: ^Canvas_State) {
	c := (^Apple_Canvas)(h.extra)
	if c.link != nil {
		send(nil, c.link, "setPaused:", NS.BOOL(false))
		return
	}
	c.link = send(^NS.Object, CA_Display_Link, "displayLinkWithTarget:selector:", (^NS.Object)(h.view), intrinsics.objc_find_selector("nvFrame:"))
	send(nil, c.link, "setPreferredFrameRateRange:", CA_Frame_Rate_Range{80, 120, 120})
	send(nil, c.link, "addToRunLoop:forMode:", send(^NS.Object, NS.RunLoop, "mainRunLoop"), NS.RunLoopCommonModes)
}

// Pauses on the first frame with nothing to redraw (also a canvas that is no longer displayed).
// UIKit still draws a canvas under a hidden view, so an animation there (a spinner) would run on
// unseen: its redraw is held until canvas_wake_hidden shows the subtree again.
@(private)
canvas_link_frame :: proc "c" (self: NS.id, _: NS.SEL, link: NS.id) {
	c := (^Apple_Canvas)(objc_handle(self, Canvas_State).extra)
	if c.redraw_queued {
		c.redraw_queued = false
		if canvas_in_hidden((^NS.Object)(self)) {
			c.hidden_held = true
		} else {
			send(nil, (^NS.Object)(self), "setNeedsDisplay")
			return
		}
	}
	send(nil, (^NS.Object)(link), "setPaused:", NS.BOOL(true))
}

@(private)
canvas_in_hidden :: proc "c" (v: ^NS.Object) -> bool {
	for v := v; v != nil; v = send(^NS.Object, v, "superview") {
		if send(NS.BOOL, v, "isHidden") do return true
	}
	return false
}

// After `v` was shown: the held redraws of the canvases under it go to the display link.
@(private)
canvas_wake_hidden :: proc "c" (v: ^NS.Object) {
	if canvas_class != nil && send(NS.BOOL, v, "isKindOfClass:", canvas_class) {
		h := objc_handle(v, Canvas_State)
		c := (^Apple_Canvas)(h.extra)
		if c.hidden_held {
			c.hidden_held = false
			c.redraw_queued = true
			canvas_link_resume(h)
		}
	}
	subs := send(^NS.Array, v, "subviews")
	for i in 0 ..< send(NS.UInteger, subs, "count") {
		canvas_wake_hidden(send(^NS.Object, subs, "objectAtIndex:", i))
	}
}

@(private)
canvas_color :: proc "c" (c: Color) -> ^NS.Object {
	return send(^UI_Color, UI_Color, "colorWithRed:green:blue:alpha:", NS.Float(c.r), NS.Float(c.g), NS.Float(c.b), NS.Float(c.a))
}

@(private)
canvas_draw_rect :: proc "c" (self: NS.id, _: NS.SEL, _: NS.Rect) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	NS.scoped_autoreleasepool() // the frame's strings, colors and fonts go with the frame
	bounds := send(NS.Rect, (^NS.Object)(self), "bounds")
	apple_canvas_draw(h, rawptr(UIGraphicsGetCurrentContext()), f64(bounds.size.width), f64(bounds.size.height))
}

// The first touch down is the pointer; the others are a pinch's.
@(private)
canvas_touch :: proc "c" (self: NS.id, touches: NS.id, kind: Pointer) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	c := (^Apple_Canvas)(h.extra)
	set := (^NS.Object)(touches)
	touch: ^NS.Object
	if kind == .Down {
		if c.touch != nil do return
		canvas_take_focus(self)
		touch = send(^NS.Object, set, "anyObject")
		c.touch = touch
	} else {
		if c.touch == nil || !bool(send(NS.BOOL, set, "containsObject:", c.touch)) do return
		touch = c.touch
		if kind == .Up || kind == .Cancel do c.touch = nil
	}
	p := send(NS.Point, touch, "locationInView:", self)
	canvas_pointer_notify(h, kind, f64(p.x), f64(p.y))
}

// UIPinchGestureRecognizer: state Began 1, Changed 2, Ended 3, Cancelled 4; the vertical scale
// from its two touches' span against the one it began with.
@(private)
canvas_pinch :: proc "c" (self: NS.id, _: NS.SEL, rec: NS.id) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	r := (^NS.Object)(rec)
	state := send(NS.Integer, r, "state")
	scale := f64(send(NS.Float, r, "scale"))
	p := send(NS.Point, r, "locationInView:", self)
	span := 0.0
	if send(NS.UInteger, r, "numberOfTouches") >= 2 {
		a := send(NS.Point, r, "locationOfTouch:inView:", NS.UInteger(0), self)
		b := send(NS.Point, r, "locationOfTouch:inView:", NS.UInteger(1), self)
		span = abs(f64(b.y - a.y))
	}
	switch state {
	case 1:
		h.scale_from = {span, 0}
		canvas_pinch_part(h, PINCH_ZOOM, .Down, f64(p.x), f64(p.y))
	case 2:
		h.pinch.scale = scale
		h.pinch.vscale = h.scale_from.x > 0 && span > 0 ? span / h.scale_from.x : 1
		canvas_pinch_part(h, PINCH_ZOOM, .Move, f64(p.x), f64(p.y))
	case 3, 4, 5:
		h.pinch.scale = scale
		canvas_pinch_part(h, PINCH_ZOOM, .Up, f64(p.x), f64(p.y))
	}
}

// UIRotationGestureRecognizer: radians since it began, clockwise positive.
@(private)
canvas_rotation :: proc "c" (self: NS.id, _: NS.SEL, rec: NS.id) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	r := (^NS.Object)(rec)
	state := send(NS.Integer, r, "state")
	p := send(NS.Point, r, "locationInView:", self)
	turn := f64(send(NS.Float, r, "rotation")) * 180 / math.PI
	switch state {
	case 1:
		canvas_pinch_part(h, PINCH_ROTATE, .Down, f64(p.x), f64(p.y))
		h.pinch.turn_from = h.pinch.rotation - turn
	case 2:
		h.pinch.rotation = h.pinch.turn_from + turn
		canvas_pinch_part(h, PINCH_ROTATE, .Move, f64(p.x), f64(p.y))
	case 3, 4, 5:
		canvas_pinch_part(h, PINCH_ROTATE, .Up, f64(p.x), f64(p.y))
	}
}

// The pinch and the rotation run together.
@(private)
canvas_simultaneous :: proc "c" (self: NS.id, _: NS.SEL, a, b: NS.id) -> NS.BOOL {
	return true
}

@(private) canvas_touches_began :: proc "c" (self: NS.id, _: NS.SEL, t: NS.id, _: NS.id) { canvas_touch(self, t, .Down) }
@(private) canvas_touches_moved :: proc "c" (self: NS.id, _: NS.SEL, t: NS.id, _: NS.id) { canvas_touch(self, t, .Move) }
@(private) canvas_touches_ended :: proc "c" (self: NS.id, _: NS.SEL, t: NS.id, _: NS.id) { canvas_touch(self, t, .Up) }
@(private) canvas_touches_cancelled :: proc "c" (self: NS.id, _: NS.SEL, t: NS.id, _: NS.id) { canvas_touch(self, t, .Cancel) }

// The offscreen context as UIKit's current one, for drawAtPoint:withAttributes:.
@(private)
apple_offscreen_enter :: proc(ctx: CGContextRef) -> rawptr {
	UIGraphicsPushContext(ctx)
	return nil
}

@(private)
apple_offscreen_leave :: proc(_: rawptr) {
	UIGraphicsPopContext()
}

@(private)
_canvas_focus :: proc(h: ^Canvas_State) {
	if !canvas_take_focus(NS.id(h.view)) do (^Apple_Canvas)(h.extra).focus_wanted = true
}

// The first responder, for a canvas with on_key in a window.
@(private)
canvas_take_focus :: proc "c" (self: NS.id) -> bool {
	v := (^NS.Object)(self)
	if objc_handle(self, Canvas_State).canvas.on_key == nil || send(^NS.Object, v, "window") == nil do return false
	return bool(send(NS.BOOL, v, "isFirstResponder")) || bool(send(NS.BOOL, v, "becomeFirstResponder"))
}

@(private)
canvas_moved_to_window :: proc "c" (self: NS.id, _: NS.SEL) {
	c := (^Apple_Canvas)(objc_handle(self, Canvas_State).extra)
	if c.focus_wanted && canvas_take_focus(self) do c.focus_wanted = false
}

@(private)
canvas_can_become_first_responder :: proc "c" (self: NS.id, _: NS.SEL) -> NS.BOOL {
	return NS.BOOL(objc_handle(self, Canvas_State).canvas.on_key != nil)
}

@(private)
canvas_resign_first_responder :: proc "c" (self: NS.id, cmd: NS.SEL) -> NS.BOOL {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	canvas_key_blur(h)
	return objc_send_super_bool(self, canvas_class, cmd)
}

// UIKeyboardHIDUsage codes.
@(private)
canvas_key_of :: proc "c" (code: NS.Integer) -> (Key, bool) {
	switch code {
	case 0x50:       return .Left, true
	case 0x4F:       return .Right, true
	case 0x52:       return .Up, true
	case 0x51:       return .Down, true
	case 0x29:       return .Escape, true
	case 0x28, 0x58: return .Enter, true
	case 0x2B:       return .Tab, true
	case 0x2C:       return .Space, true
	case 0x4B:       return .Page_Up, true
	case 0x4E:       return .Page_Down, true
	case 0x4A:       return .Home, true
	case 0x4D:       return .End, true
	}
	return {}, false
}

// Each press with a UIKey to on_key; the presses it left (or all, without a key) go to super.
@(private)
canvas_presses :: proc "c" (self: NS.id, cmd: NS.SEL, presses, event: NS.id, down: bool) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	left := send(^NS.Object, objc_class_object("NSMutableSet"), "set")
	all := send(^NS.Array, (^NS.Object)(presses), "allObjects")
	for i in 0 ..< send(NS.UInteger, all, "count") {
		press := send(^NS.Object, all, "objectAtIndex:", i)
		key := send(^NS.Object, press, "key")
		if key != nil {
			k, ok := canvas_key_of(send(NS.Integer, key, "keyCode"))
			f := send(NS.Integer, key, "modifierFlags") // UIKeyModifierFlags: AppKit's bits
			m: Modifiers
			if f & (1 << 17) != 0 do m += {.Shift}
			if f & (1 << 18) != 0 do m += {.Ctrl}
			if f & (1 << 19) != 0 do m += {.Alt}
			if f & (1 << 20) != 0 do m += {.Cmd}
			if ok && canvas_key_notify(h, k, down, m) do continue
		}
		send(nil, left, "addObject:", press)
	}
	if send(NS.UInteger, left, "count") > 0 do objc_send_super_2(self, canvas_class, cmd, NS.id(left), event)
}

@(private) canvas_presses_began :: proc "c" (self: NS.id, cmd: NS.SEL, p: NS.id, e: NS.id) { canvas_presses(self, cmd, p, e, true) }
@(private) canvas_presses_ended :: proc "c" (self: NS.id, cmd: NS.SEL, p: NS.id, e: NS.id) { canvas_presses(self, cmd, p, e, false) }
