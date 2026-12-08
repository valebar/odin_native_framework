#+build linux:default
#+private
package nv

// Linux Row / Column backend: a holder (node_linux.odin) whose children the core places.

@(private)
_flex_create :: proc(f: Flex) -> View {
	box := gx_holder_new()
	for c in f.children do gx_box_append(box, (^GtkWidget)(c.view))
	return View(box)
}
