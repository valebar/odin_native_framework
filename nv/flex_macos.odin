#+build darwin:default
#+private
package nv

// macOS Row / Column backend: a flipped NSView holding the children, which the core places.

import NS "core:sys/darwin/Foundation"

@(private)
_flex_create :: proc(f: Flex) -> View {
	root := objc_own(flipped_view_new())
	for c in f.children do send(nil, root, "addSubview:", (^NS.Object)(c.view)) // retains it; the child's +1 belongs to its creator's scope
	return View(root)
}
