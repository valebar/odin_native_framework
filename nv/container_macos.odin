#+build darwin:default
#+private
package nv

// macOS container backend: one flipped, layer-backed NSView, the border box: the layer draws the
// background, the rounded corners and the border (inside its bounds) and clips the child, which the
// core places inside the border and padding.

import NS "core:sys/darwin/Foundation"

@(private)
_container_init :: proc(h: ^Container_State) {
	root := objc_own(flipped_view_new())
	c := &h.container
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
	if .Color not_in parts do return
	c := h.container.color
	layer := send(^NS.Object, (^NS.Object)(h.root), "layer")
	send(nil, layer, "setBackgroundColor:", c.a > 0 ? send(rawptr, canvas_color(c), "CGColor") : nil)
}
