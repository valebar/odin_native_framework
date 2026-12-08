#+build js
#+private
package nv

// Web Row / Column backend: a div whose children the core places (node.odin, js_place).

@(private)
_flex_create :: proc(f: Flex) -> View {
	box := web_create("div", f.axis == .Horizontal ? "nv-row" : "nv-col")
	for c in f.children do js_append(box, web_id(c.view))
	return web_view(box)
}
