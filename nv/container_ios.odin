#+build darwin:ios
#+private
package nv

// iOS container backend: one plain UIView, the border box: its layer draws the background, the
// rounded corners and the border (inside its bounds) and clips the child, which the core places
// inside the border and padding.

import NS "core:sys/darwin/Foundation"

@(private)
_container_init :: proc(h: ^Container_State) {
	root := objc_own(holder_view_new())
	c := &h.container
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
	if .Color not_in parts do return
	c := h.container.color
	ui_view_set_background_color((^UI_View)(h.root), c.a > 0 ? (^UI_Color)(canvas_color(c)) : nil)
}
