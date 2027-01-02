#+build darwin:default
#+private
package nv

// macOS canvas backend: an NSView subclass, NVCanvasView, registered at runtime. It is flipped
// (origin top-left), draws in drawRect: through cg.odin, and reports the left mouse button, the
// scroll wheel / trackpad (scrollWheel:) and the trackpad's pinch (magnifyWithEvent: and
// rotateWithEvent:, one pinch through canvas_pinch_part), each passed on up the responder chain
// without its callback. With on_key it accepts the first responder (on a click, canvas_focus) and
// reports keyDown: / keyUp:; what on_key leaves goes on up the chain. The mouse cursor: cursor_macos.odin.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"
import AK "vendor:darwin/AppKit"

@(private) canvas_class: NS.Class

@(private)
_canvas_init :: proc(h: ^Canvas_State) {
	cls := objc_class(&canvas_class, "NVCanvasView", "NSView", {
		{"drawRect:", auto_cast canvas_draw_rect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"},
		{"isFlipped", auto_cast canvas_yes, "B@:"},
		{"acceptsFirstMouse:", auto_cast canvas_yes, "B@:@"},
		{"hitTest:", auto_cast canvas_hit_test, "@@:{CGPoint=dd}"},
		{"mouseDown:", auto_cast canvas_mouse_down, "v@:@"},
		{"mouseDragged:", auto_cast canvas_mouse_dragged, "v@:@"},
		{"mouseUp:", auto_cast canvas_mouse_up, "v@:@"},
		{"scrollWheel:", auto_cast canvas_scroll_wheel, "v@:@"},
		{"magnifyWithEvent:", auto_cast canvas_magnify, "v@:@"},
		{"rotateWithEvent:", auto_cast canvas_rotate, "v@:@"},
		{"acceptsFirstResponder", auto_cast canvas_accepts_first_responder, "B@:"},
		{"resignFirstResponder", auto_cast canvas_resign_first_responder, "B@:"},
		{"keyDown:", auto_cast canvas_key_down, "v@:@"},
		{"keyUp:", auto_cast canvas_key_up, "v@:@"},
		{"viewDidMoveToWindow", auto_cast canvas_moved_to_window, "v@:"},
		{"view:stringForToolTip:point:userData:", auto_cast canvas_tooltip_string, "@@:@q{CGPoint=dd}^v"},
		{"mouseMoved:", auto_cast canvas_mouse_moved, "v@:@"},
		{"mouseEntered:", auto_cast canvas_mouse_moved, "v@:@"},
		{"mouseExited:", auto_cast canvas_mouse_exited, "v@:@"},
		{"cursorUpdate:", auto_cast canvas_cursor_update, "v@:@"},
		{"nvFrame:", auto_cast canvas_link_frame, "v@:@"},
	})
	obj := objc_alloc_with_handle(cls, h)
	view := objc_own(send(^AK.View, (^AK.View)(obj), "initWithFrame:", NS.Rect{{0, 0}, {400, 300}}))

	// From the macOS 14 SDK a view no longer clips its drawing to its bounds by default.
	if send(NS.BOOL, view, "respondsToSelector:", intrinsics.objc_find_selector("setClipsToBounds:")) {
		send(nil, view, "setClipsToBounds:", NS.BOOL(true))
	}

	canvas_cursor_track(view)

	h.root = View(view)
	h.view = view
	apple_canvas_init(h)
	if h.canvas.metal do canvas_metal_init(h, view)
}

@(private)
_canvas_redraw :: proc(h: ^Canvas_State) {
	if apple_canvas_park_redraw(h) do return
	send(nil, (^AK.View)(h.view), "setNeedsDisplay:", NS.BOOL(true))
}

@(private)
canvas_color :: proc "c" (c: Color) -> ^NS.Object {
	return send(^AK.Color, AK.Color, "colorWithSRGBRed:green:blue:alpha:", NS.Float(c.r), NS.Float(c.g), NS.Float(c.b), NS.Float(c.a))
}

@(private)
canvas_yes :: proc "c" (_: NS.id, _: NS.SEL) -> NS.BOOL {
	return true
}

@(private)
canvas_draw_rect :: proc "c" (self: NS.id, _: NS.SEL, _: NS.Rect) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	NS.scoped_autoreleasepool() // the frame's strings, colors and fonts go with the frame
	gc := send(^Graphics_Context, Graphics_Context, "currentContext")
	bounds := send(NS.Rect, (^NS.Object)(self), "bounds")
	apple_canvas_draw(h, send(rawptr, gc, "CGContext"), f64(bounds.size.width), f64(bounds.size.height))
}

// NSEventModifierFlags: Shift, Control, Option, Command.
@(private)
canvas_mods :: proc "c" (event: NS.id) -> Modifiers {
	f := send(NS.UInteger, (^NS.Object)(event), "modifierFlags")
	m: Modifiers
	if f & (1 << 17) != 0 do m += {.Shift}
	if f & (1 << 18) != 0 do m += {.Ctrl}
	if f & (1 << 19) != 0 do m += {.Alt}
	if f & (1 << 20) != 0 do m += {.Cmd}
	return m
}

@(private)
canvas_location :: proc "c" (self: NS.id, event: NS.id) -> NS.Point {
	return send(NS.Point, (^NS.Object)(self), "convertPoint:fromView:", send(NS.Point, (^NS.Object)(event), "locationInWindow"), NS.id(nil))
}

@(private)
canvas_mouse :: proc "c" (self: NS.id, event: NS.id, kind: Pointer) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	p := canvas_location(self, event)
	canvas_pointer_notify(h, kind, f64(p.x), f64(p.y), canvas_mods(event))
}

@(private)
canvas_mouse_dragged :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) {
	canvas_cursor_event(self, e, held = true)
	canvas_mouse(self, e, .Move)
}

// Released off the canvas: its exit comes only now, if at all. Before on_pointer, which may pop the page.
@(private)
canvas_mouse_up :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) {
	canvas_cursor_event(self, e)
	canvas_mouse(self, e, g_press_taken ? .Cancel : .Up) // a Scroll's hdrag took the press
}

// A passive canvas (canvas_passive) is never hit: the click goes to the view under it.
@(private)
canvas_hit_test :: proc "c" (self: NS.id, cmd: NS.SEL, p: NS.Point) -> NS.id {
	if canvas_passive(objc_handle(self, Canvas_State).canvas) do return nil
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(canvas_class)}
	return (proc "c" (^OBJC.objc_super, NS.SEL, NS.Point) -> NS.id)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, p)
}

@(private)
canvas_mouse_down :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) {
	canvas_take_focus(self)
	canvas_cursor_event(self, e)
	canvas_mouse(self, e, .Down)
}

// scrollingDelta is positive when the content should move down / right (towards the top / left),
// the opposite of on_scroll; without precise deltas (a mouse wheel) it counts lines.
@(private)
canvas_scroll_wheel :: proc "c" (self: NS.id, _: NS.SEL, event: NS.id) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	if h.canvas.on_scroll == nil {
		next := send(^NS.Object, (^NS.Object)(self), "nextResponder")
		if next != nil do send(nil, next, "scrollWheel:", event)
		return
	}
	e := (^NS.Object)(event)
	dx, dy := f64(send(NS.Float, e, "scrollingDeltaX")), f64(send(NS.Float, e, "scrollingDeltaY"))
	precise := bool(send(NS.BOOL, e, "hasPreciseScrollingDeltas"))
	if !precise {
		dx, dy = dx * SCROLL_LINE, dy * SCROLL_LINE
	}
	p := canvas_location(self, event)
	canvas_scroll_notify(h, -dx, -dy, {f64(p.x), f64(p.y), true, precise}, canvas_mods(event))
}

// The trackpad's pinch: NSEventPhase Began 1, Changed 4, Ended 8, Cancelled 16; the scale adds up
// the magnifications, as Flutter's macOS embedder does.
@(private)
canvas_magnify :: proc "c" (self: NS.id, _: NS.SEL, event: NS.id) {
	canvas_gesture(self, event, PINCH_ZOOM)
}

// The trackpad's rotation: degrees, counterclockwise positive, added up.
@(private)
canvas_rotate :: proc "c" (self: NS.id, _: NS.SEL, event: NS.id) {
	canvas_gesture(self, event, PINCH_ROTATE)
}

@(private)
canvas_gesture :: proc "c" (self: NS.id, event: NS.id, part: u8) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	if h.canvas.on_scale == nil {
		next := send(^NS.Object, (^NS.Object)(self), "nextResponder")
		if next == nil do return
		if part == PINCH_ZOOM do send(nil, next, "magnifyWithEvent:", event)
		else do send(nil, next, "rotateWithEvent:", event)
		return
	}
	e := (^NS.Object)(event)
	phase := send(NS.UInteger, e, "phase")
	p := canvas_location(self, event)
	mods := canvas_mods(event)
	if phase & 1 != 0 do canvas_pinch_part(h, part, .Down, f64(p.x), f64(p.y), mods)
	if phase & (1 | 4) != 0 {
		if part == PINCH_ZOOM {
			mag := f64(send(NS.Float, e, "magnification"))
			h.pinch.scale += mag
			h.pinch.vscale = h.pinch.scale
			if mag != 0 do canvas_pinch_part(h, part, .Move, f64(p.x), f64(p.y), mods)
		} else {
			turn := f64(send(f32, e, "rotation"))
			h.pinch.rotation -= turn
			if turn != 0 do canvas_pinch_part(h, part, .Move, f64(p.x), f64(p.y), mods)
		}
	}
	if phase & (8 | 16) != 0 do canvas_pinch_part(h, part, .Up, f64(p.x), f64(p.y), mods)
}

// The offscreen context as the current NSGraphicsContext (flipped), for drawAtPoint:withAttributes:.
@(private)
apple_offscreen_enter :: proc(ctx: CGContextRef) -> rawptr {
	send(nil, Graphics_Context, "saveGraphicsState")
	gc := send(^Graphics_Context, Graphics_Context, "graphicsContextWithCGContext:flipped:", rawptr(ctx), NS.BOOL(true))
	send(nil, Graphics_Context, "setCurrentContext:", gc)
	return nil
}

@(private)
apple_offscreen_leave :: proc(_: rawptr) {
	send(nil, Graphics_Context, "restoreGraphicsState")
}

@(private)
_canvas_focus :: proc(h: ^Canvas_State) {
	if !canvas_take_focus(NS.id(h.view)) do (^Apple_Canvas)(h.extra).focus_wanted = true
}

// The first responder, for a canvas with on_key in a window.
@(private)
canvas_take_focus :: proc "c" (self: NS.id) -> bool {
	if objc_handle(self, Canvas_State).canvas.on_key == nil do return false
	window := send(^NS.Object, (^NS.Object)(self), "window")
	return window != nil && bool(send(NS.BOOL, window, "makeFirstResponder:", self))
}

@(private)
canvas_moved_to_window :: proc "c" (self: NS.id, _: NS.SEL) {
	c := (^Apple_Canvas)(objc_handle(self, Canvas_State).extra)
	if c.focus_wanted && canvas_take_focus(self) do c.focus_wanted = false
}

@(private)
canvas_accepts_first_responder :: proc "c" (self: NS.id, _: NS.SEL) -> NS.BOOL {
	return NS.BOOL(objc_handle(self, Canvas_State).canvas.on_key != nil)
}

@(private)
canvas_resign_first_responder :: proc "c" (self: NS.id, cmd: NS.SEL) -> NS.BOOL {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	canvas_key_blur(h)
	return objc_send_super_bool(self, canvas_class, cmd)
}

// kVK_* codes.
@(private)
canvas_key_of :: proc "c" (code: u16) -> (Key, bool) {
	switch code {
	case 123:     return .Left, true
	case 124:     return .Right, true
	case 125:     return .Down, true
	case 126:     return .Up, true
	case 53:      return .Escape, true
	case 36, 76:  return .Enter, true
	case 48:      return .Tab, true
	case 49:      return .Space, true
	case 116:     return .Page_Up, true
	case 121:     return .Page_Down, true
	case 115:     return .Home, true
	case 119:     return .End, true
	}
	return {}, false
}

@(private)
canvas_key :: proc "c" (self: NS.id, event: NS.id, down: bool) {
	h := objc_handle(self, Canvas_State)
	context = h.ctx
	if key, ok := canvas_key_of(send(u16, (^NS.Object)(event), "keyCode")); ok && canvas_key_notify(h, key, down, canvas_mods(event)) do return
	if next := send(^NS.Object, (^NS.Object)(self), "nextResponder"); next != nil {
		if down do send(nil, next, "keyDown:", event)
		else do send(nil, next, "keyUp:", event)
	}
}

@(private) canvas_key_down :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) { canvas_key(self, e, true) }
@(private) canvas_key_up   :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) { canvas_key(self, e, false) }
