#+build darwin:default
#+private
package nv

// macOS container backend: one flipped, layer-backed NSView, the border box: the layer draws the
// background, the rounded corners and the border (inside its bounds) and clips the child, which the
// core places inside the border and padding. With on_tap it is an NVTapView: mouseDown: presses,
// a drag in or out of the bounds presses or releases, mouseUp: inside taps; its hitTest: takes
// what a label would get, since a label's NSTextField keeps its clicks.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private = "file") tap_class: NS.Class

@(private)
_container_init :: proc(h: ^Container_State) {
	c := &h.container
	root: ^NS.Object
	if c.on_tap != nil {
		cls := objc_class(&tap_class, "NVTapView", "NSView", {
			{"isFlipped", auto_cast canvas_yes, "B@:"},
			{"hitTest:", auto_cast tap_hit, "@@:{CGPoint=dd}"},
			{"mouseDown:", auto_cast tap_mouse_down, "v@:@"},
			{"mouseDragged:", auto_cast tap_mouse_dragged, "v@:@"},
			{"mouseUp:", auto_cast tap_mouse_up, "v@:@"},
		})
		root = objc_own(send(^NS.Object, (^NS.Object)(objc_alloc_with_handle(cls, h)), "initWithFrame:", NS.Rect{}))
		send(nil, root, "setAutoresizesSubviews:", NS.BOOL(false))
	} else {
		root = objc_own(flipped_view_new())
	}
	send(nil, root, "setWantsLayer:", NS.BOOL(true))
	layer := send(^NS.Object, root, "layer")
	send(nil, layer, "setCornerRadius:", NS.Float(c.radius))
	send(nil, layer, "setMasksToBounds:", NS.BOOL(true))
	if c.border_width > 0 {
		send(nil, layer, "setBorderWidth:", NS.Float(c.border_width))
		send(nil, layer, "setBorderColor:", send(rawptr, canvas_color(c.border_color), "CGColor"))
	}
	if c.child != nil do send(nil, root, "addSubview:", (^NS.Object)(c.child)) // retains it; the child's +1 belongs to its creator's scope
	h.root = View(root)
	_container_update(h, {.Color})
}

// The size is the core's.
@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if parts & {.Color, .Pressed} == {} do return
	c := container_fill(h)
	layer := send(^NS.Object, (^NS.Object)(h.root), "layer")
	send(nil, layer, "setBackgroundColor:", c.a > 0 ? send(rawptr, canvas_color(c), "CGColor") : nil)
}

// A label's click is the row's; a control's (a button, a field, a canvas) stays its own.
@(private = "file")
tap_hit :: proc "c" (self: NS.id, cmd: NS.SEL, p: NS.Point) -> NS.id {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(OBJC.object_getClass(self))}
	hit := (^NS.Object)((proc "c" (^OBJC.objc_super, NS.SEL, NS.Point) -> NS.id)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, p))
	if hit == nil || hit == (^NS.Object)(self) do return NS.id(hit)
	if send(NS.BOOL, hit, "isKindOfClass:", intrinsics.objc_find_class("NSTextField")) && !send(NS.BOOL, hit, "isEditable") && !send(NS.BOOL, hit, "isSelectable") do return self
	return NS.id(hit)
}

@(private = "file")
tap_inside :: proc "c" (self: NS.id, e: NS.id) -> bool {
	v := (^NS.Object)(self)
	p := send(NS.Point, v, "convertPoint:fromView:", send(NS.Point, (^NS.Object)(e), "locationInWindow"), NS.id(nil))
	b := send(NS.Rect, v, "bounds")
	return p.x >= b.origin.x && p.y >= b.origin.y && p.x < b.origin.x + b.size.width && p.y < b.origin.y + b.size.height
}

@(private = "file")
tap_mouse_down :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	container_press_notify(h, true)
}

@(private = "file")
tap_mouse_dragged :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	container_press_notify(h, tap_inside(self, e))
}

@(private = "file")
tap_mouse_up :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	pressed := h.pressed
	container_press_notify(h, false)
	if pressed && tap_inside(self, e) do container_tap_notify(h)
}
