#+build darwin:default
#+private
package nv

// macOS Layout backend: a flipped NSView holding the child; the core's layout calls on_layout.

import NS "core:sys/darwin/Foundation"

@(private)
_layout_init :: proc(h: ^Layout_State) {
	root := objc_own(flipped_view_new())
	send(nil, root, "addSubview:", (^NS.Object)(h.layout.child)) // retains it; the child's +1 belongs to its creator's scope
	h.root = View(root)
}
