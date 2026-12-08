#+build js
#+private
package nv

// Web Layout backend: a div holding the child; the core reports its size (layout_notify).

@(private)
_layout_init :: proc(h: ^Layout_State) {
	root := web_create("div", "nv-layout")
	js_append(root, web_id(h.layout.child))
	h.root = web_view(root)
}
