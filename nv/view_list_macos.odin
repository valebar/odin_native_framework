#+build darwin:default
#+private
package nv

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

// macOS View_List holders: a flipped NSView clipping its rows (layer-backed), as a Flex holds its
// children; a row taken out leaves at once, kept alive until the run loop's pool drains.

_holder_create :: proc() -> View {
	root := objc_own(flipped_view_new())
	send(nil, root, "setWantsLayer:", NS.BOOL(true))
	send(nil, send(^NS.Object, root, "layer"), "setMasksToBounds:", NS.BOOL(true))
	return View(root)
}

_holder_add :: proc(holder, child: View) {
	send(nil, (^NS.Object)(holder), "addSubview:", (^NS.Object)(child))
}

_holder_remove :: proc(holder, child: View, scope: ^Scope) {
	o := (^NS.Object)(child)
	send(nil, o, "retain") // this may run inside one of the child's actions
	send(nil, o, "autorelease")
	view_remove_from_superview((^AK.View)(o))
	scope_retire(scope)
}
