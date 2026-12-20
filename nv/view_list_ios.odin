#+build darwin:ios
#+private
package nv

import NS "core:sys/darwin/Foundation"

// iOS View_List holders: a holder UIView clipping its rows, as a Flex holds its children; a row
// taken out leaves at once, kept alive until the run loop's pool drains.

_holder_create :: proc() -> View {
	root := objc_own(holder_view_new())
	ui_view_set_masks_to_bounds((^UI_View)(root), true)
	return View(root)
}

_holder_add :: proc(holder, child: View) {
	send(nil, (^NS.Object)(holder), "addSubview:", (^NS.Object)(child))
}

_holder_remove :: proc(holder, child: View, scope: ^Scope) {
	o := (^NS.Object)(child)
	send(nil, o, "retain") // this may run inside one of the child's actions
	send(nil, o, "autorelease")
	ui_view_remove_from_superview((^UI_View)(o))
	scope_retire(scope)
}
