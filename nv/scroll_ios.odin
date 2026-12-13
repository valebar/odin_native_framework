#+build darwin:ios
#+private
package nv

// iOS Scroll backend: a UIScrollView with the child as its subview, in content coordinates; the
// core sets the content size and UIKit scrolls it. With on_refresh an NVRefreshPan target on its
// pan recognizer follows a drag that began at the top (its translation) for the pull, while UIKit
// scrolls and bounces as usual.

import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private = "file") pan_class: NS.Class

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	sv := objc_own(send(^NS.Object, objc_class_object("UIScrollView"), "new"))
	send(nil, sv, "setContentInsetAdjustmentBehavior:", NS.Integer(2)) // never: the page's holder keeps the safe area
	send(nil, sv, "setAutoresizesSubviews:", NS.BOOL(false))
	send(nil, sv, "addSubview:", (^NS.Object)(h.scroll.child)) // retains it; the child's +1 belongs to its creator's scope
	h.root = View(sv)
	if h.scroll.on_refresh != nil {
		send(nil, sv, "setAlwaysBounceVertical:", NS.BOOL(true)) // the pan begins over short content too
		cls := objc_class(&pan_class, "NVRefreshPan", "NSObject", {{"pan:", auto_cast refresh_pan, "v@:@"}})
		target := objc_own(send(^NS.Object, (^NS.Object)(objc_alloc_with_handle(cls, h)), "init")) // a recognizer doesn't retain its targets
		send(nil, send(^NS.Object, sv, "panGestureRecognizer"), "addTarget:action:", target, OBJC.sel_registerName("pan:"))
	}
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	o := (^NS.Object)(old)
	send(nil, o, "retain") // the swap may run inside one of old's actions
	send(nil, o, "autorelease")
	ui_view_remove_from_superview((^UI_View)(o))
	send(nil, (^NS.Object)(h.root), "addSubview:", (^NS.Object)(h.scroll.child))
	scope_retire(old_scope)
}

// UIGestureRecognizerState: Began 1, Changed 2, Ended 3, Cancelled 4, Failed 5.
@(private = "file")
refresh_pan :: proc "c" (self: NS.id, _: NS.SEL, g: NS.id) {
	h := objc_handle(self, Scroll_State)
	context = g_main_ctx
	r := (^NS.Object)(g)
	state := send(NS.Integer, r, "state")
	if state == 1 do h.drag_top = _scroll_offset(h) <= 0.5
	if !h.drag_top do return
	y := f64(send(NS.Point, r, "translationInView:", (^NS.Object)(h.root)).y)
	switch state {
	case 1, 2: scroll_pull_notify(h, .Move, y)
	case 3:    scroll_pull_notify(h, .Up, y)
	case:      scroll_pull_notify(h, .Cancel, y)
	}
	if state >= 3 do h.drag_top = false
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
