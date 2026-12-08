#+build darwin:ios
#+private
package nv

// iOS Row / Column backend: a plain UIView holding the children, which the core places.

import NS "core:sys/darwin/Foundation"

@(private)
_flex_create :: proc(f: Flex) -> View {
	root := objc_own(holder_view_new())
	for c in f.children do send(nil, root, "addSubview:", (^NS.Object)(c.view)) // retains it; the child's +1 belongs to its creator's scope
	return View(root)
}
