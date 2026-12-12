#+build darwin:ios
#+private
package nv

// iOS container backend: one plain UIView, the border box: its layer draws the background, the
// rounded corners and the border (inside its bounds) and clips the child, which the core places
// inside the border and padding. With on_tap it is an NVTapView: a touch presses, moving out or
// back in releases or presses again, lifting it inside taps, a cancel (a scroll view took it)
// releases. A label ignores touches, so its touch is the row's; a control inside keeps its own.

import NS "core:sys/darwin/Foundation"

@(private = "file") tap_class: NS.Class

@(private)
_container_init :: proc(h: ^Container_State) {
	c := &h.container
	root: ^UI_View
	if c.on_tap != nil {
		cls := objc_class(&tap_class, "NVTapView", "UIView", {
			{"touchesBegan:withEvent:", auto_cast tap_touches_began, "v@:@@"},
			{"touchesMoved:withEvent:", auto_cast tap_touches_moved, "v@:@@"},
			{"touchesEnded:withEvent:", auto_cast tap_touches_ended, "v@:@@"},
			{"touchesCancelled:withEvent:", auto_cast tap_touches_cancelled, "v@:@@"},
		})
		root = objc_own(send(^UI_View, (^UI_View)(objc_alloc_with_handle(cls, h)), "initWithFrame:", NS.Rect{}))
		send(nil, root, "setAutoresizesSubviews:", NS.BOOL(false))
	} else {
		root = objc_own(holder_view_new())
	}
	ui_view_set_corner_radius(root, NS.Float(c.radius))
	if c.border_width > 0 do ui_view_set_layer_border(root, (^UI_Color)(canvas_color(c.border_color)), NS.Float(c.border_width))
	ui_view_set_masks_to_bounds(root, true)
	if c.child != nil do send(nil, root, "addSubview:", (^NS.Object)(c.child)) // retains it; the child's +1 belongs to its creator's scope
	h.root = View(root)
	_container_update(h, {.Color})
}

// The size is the core's.
@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if parts & {.Color, .Pressed} == {} do return
	c := container_fill(h)
	ui_view_set_background_color((^UI_View)(h.root), c.a > 0 ? (^UI_Color)(canvas_color(c)) : nil)
}

@(private = "file")
tap_inside :: proc "c" (self: NS.id, touches: NS.id) -> bool {
	touch := send(^NS.Object, (^NS.Object)(touches), "anyObject")
	if touch == nil do return false
	p := send(NS.Point, touch, "locationInView:", self)
	b := send(NS.Rect, (^NS.Object)(self), "bounds")
	return p.x >= b.origin.x && p.y >= b.origin.y && p.x < b.origin.x + b.size.width && p.y < b.origin.y + b.size.height
}

@(private = "file")
tap_touches_began :: proc "c" (self: NS.id, _: NS.SEL, _, _: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	container_press_notify(h, true)
}

@(private = "file")
tap_touches_moved :: proc "c" (self: NS.id, _: NS.SEL, touches, _: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	container_press_notify(h, tap_inside(self, touches))
}

@(private = "file")
tap_touches_ended :: proc "c" (self: NS.id, _: NS.SEL, touches, _: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	pressed := h.pressed
	container_press_notify(h, false)
	if pressed && tap_inside(self, touches) do container_tap_notify(h)
}

@(private = "file")
tap_touches_cancelled :: proc "c" (self: NS.id, _: NS.SEL, _, _: NS.id) {
	h := objc_handle(self, Container_State)
	context = h.ctx
	container_press_notify(h, false)
}
