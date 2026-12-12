#+build js
#+private
package nv

// Web container backend: one div, the border box the core places, with the background, the corners,
// the border (an inset shadow, so the core's child offsets count from its outer edge) and a clip to
// the rounded box. The margin, padding and size are the core's (node.odin). A tap row (on_tap) is
// pressed and tapped in nv.js (EV.TAP): the ink is CSS, no call into the app until the click.

import "core:fmt"

@(private)
_container_init :: proc(h: ^Container_State) {
	c := &h.container
	root := web_create("div", c.on_tap != nil ? "nv-container nv-tap" : "nv-container")
	if c.on_tap != nil {
		if c.ink.a > 0 do js_style(root, "--nv-ink", web_color(c.ink))
		js_listen(root, .Tap, h, 0)
	}
	if c.border_width > 0 do js_style(root, "box-shadow", fmt.tprintf("inset 0 0 0 %s %s", web_px(c.border_width), web_color(c.border_color)))
	if c.radius > 0 do js_style(root, "border-radius", web_px(c.radius))
	h.root = web_view(root)
	_container_update(h, {.Color})
	if c.child != nil do js_append(root, web_id(c.child))
}

@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if .Color in parts {
		c := h.container.color
		js_style(web_id(h.root), "background-color", c.a > 0 ? web_color(c) : "transparent")
	}
}
