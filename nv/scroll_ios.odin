#+build darwin:ios
#+private
package nv

// iOS Scroll backend: a UIScrollView with the child as its subview, in content coordinates; the
// core sets the content size and UIKit scrolls it.

import NS "core:sys/darwin/Foundation"

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	sv := objc_own(send(^NS.Object, objc_class_object("UIScrollView"), "new"))
	send(nil, sv, "setContentInsetAdjustmentBehavior:", NS.Integer(2)) // never: the page's holder keeps the safe area
	send(nil, sv, "setAutoresizesSubviews:", NS.BOOL(false))
	send(nil, sv, "addSubview:", (^NS.Object)(h.scroll.child)) // retains it; the child's +1 belongs to its creator's scope
	h.root = View(sv)
}

@(private)
_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	sv := (^NS.Object)(h.root)
	if .Content in parts {
		send(nil, sv, "setContentSize:", NS.Size{0, NS.Float(h.content.y)}) // no width: a frame rounded narrower would pan sideways
		limit := max(h.content.y - h.viewport.y, 0) // UIKit leaves the offset past a shrunk content
		if _scroll_offset(h) > limit do send(nil, sv, "setContentOffset:animated:", NS.Point{0, NS.Float(limit)}, NS.BOOL(false))
	}
	if .Offset in parts do send(nil, sv, "setContentOffset:animated:", NS.Point{0, NS.Float(h.offset)}, NS.BOOL(false))
}

@(private)
_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	return f64(send(NS.Point, (^NS.Object)(h.root), "contentOffset").y)
}

@(private)
_scroll_bar_width :: proc() -> f64 { return 0 } // overlaid
