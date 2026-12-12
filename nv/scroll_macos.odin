#+build darwin:default
#+private
package nv

// macOS Scroll backend: an NSScrollView whose document view is a flipped holder with the child,
// sized to the content by the core; AppKit scrolls it.

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

_scroll_init :: proc(h: ^Scroll_State) {
	sv := objc_own(scroll_view_new({}))
	scroll_view_set_has_vertical_scroller(sv, true)
	send(nil, sv, "setAutohidesScrollers:", NS.BOOL(true))
	send(nil, sv, "setDrawsBackground:", NS.BOOL(false))
	send(nil, sv, "setAutomaticallyAdjustsContentInsets:", NS.BOOL(false))
	send(nil, sv, "setHorizontalScrollElasticity:", NS.Integer(1)) // none: a frame rounded narrower than the content must not bounce sideways
	doc := objc_own(flipped_view_new())
	send(nil, doc, "addSubview:", (^NS.Object)(h.scroll.child)) // retains it; the child's +1 belongs to its creator's scope
	scroll_view_set_document_view(sv, (^AK.View)(doc))
	h.native = doc
	h.root = View(sv)
}

_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	sv := (^NS.Object)(h.root)
	clip := send(^NS.Object, sv, "contentView")
	if .Content in parts {
		send(nil, (^NS.Object)(h.native), "setFrameSize:", NS.Size{NS.Float(h.content.x), NS.Float(h.content.y)})
		limit := max(h.content.y - h.viewport.y, 0)
		if f64(send(NS.Rect, clip, "bounds").origin.y) > limit do send(nil, clip, "scrollToPoint:", NS.Point{0, NS.Float(limit)})
	}
	if .Offset in parts do send(nil, clip, "scrollToPoint:", NS.Point{0, NS.Float(h.offset)})
	send(nil, sv, "reflectScrolledClipView:", clip)
}

_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	clip := send(^NS.Object, (^NS.Object)(h.root), "contentView")
	return f64(send(NS.Rect, clip, "bounds").origin.y)
}

// A legacy scroller's width when the system prefers them (a mouse, or "Always" in Settings).
_scroll_bar_width :: proc() -> f64 {
	cls := objc_class_object("NSScroller")
	if send(NS.Integer, cls, "preferredScrollerStyle") != 0 do return 0 // NSScrollerStyleOverlay
	return f64(send(NS.Float, cls, "scrollerWidthForControlSize:scrollerStyle:", NS.Integer(0), NS.Integer(0)))
}
