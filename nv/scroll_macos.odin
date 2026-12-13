#+build darwin:default
#+private
package nv

// macOS Scroll backend: an NSScrollView whose document view is a flipped holder with the child,
// sized to the content by the core; AppKit scrolls it. With on_refresh it is an NVRefreshScroll,
// whose scrollWheel: follows a touchpad scroll that began at the top (its phases, not the
// momentum's) for the pull, then lets AppKit scroll and rubber-band as usual.

import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"
import AK "vendor:darwin/AppKit"

@(private = "file") refresh_class: NS.Class

_scroll_init :: proc(h: ^Scroll_State) {
	sv: ^NS.Object
	if h.scroll.on_refresh != nil {
		cls := objc_class(&refresh_class, "NVRefreshScroll", "NSScrollView", {{"scrollWheel:", auto_cast refresh_wheel, "v@:@"}})
		sv = objc_own(send(^NS.Object, (^NS.Object)(objc_alloc_with_handle(cls, h)), "initWithFrame:", NS.Rect{}))
	} else {
		sv = (^NS.Object)(objc_own(scroll_view_new({})))
	}
	scroll_view_set_has_vertical_scroller((^Scroll_View)(sv), true)
	send(nil, sv, "setAutohidesScrollers:", NS.BOOL(true))
	send(nil, sv, "setDrawsBackground:", NS.BOOL(false))
	send(nil, sv, "setAutomaticallyAdjustsContentInsets:", NS.BOOL(false))
	send(nil, sv, "setHorizontalScrollElasticity:", NS.Integer(1)) // none: a frame rounded narrower than the content must not bounce sideways
	doc := objc_own(flipped_view_new())
	send(nil, doc, "addSubview:", (^NS.Object)(h.scroll.child)) // retains it; the child's +1 belongs to its creator's scope
	scroll_view_set_document_view((^Scroll_View)(sv), (^AK.View)(doc))
	h.native = doc
	h.root = View(sv)
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	o := (^NS.Object)(old)
	send(nil, o, "retain") // the swap may run inside one of old's actions
	send(nil, o, "autorelease")
	view_remove_from_superview((^AK.View)(o))
	send(nil, (^NS.Object)(h.native), "addSubview:", (^NS.Object)(h.scroll.child))
	scope_retire(old_scope)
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

// NSEventPhase
@(private = "file") PHASE_BEGAN     :: 0x1
@(private = "file") PHASE_CHANGED   :: 0x4
@(private = "file") PHASE_ENDED     :: 0x8
@(private = "file") PHASE_CANCELLED :: 0x10
@(private = "file") PHASE_MAY_BEGIN :: 0x20

// scrollingDeltaY is positive towards the top whichever way the user scrolls; drag_y adds it up.
@(private = "file")
refresh_wheel :: proc "c" (self: NS.id, cmd: NS.SEL, e: NS.id) {
	h := objc_handle(self, Scroll_State)
	context = g_main_ctx
	ev := (^NS.Object)(e)
	phase := send(NS.UInteger, ev, "phase")
	if send(NS.UInteger, ev, "momentumPhase") == 0 && phase != 0 {
		if phase & (PHASE_BEGAN | PHASE_MAY_BEGIN) != 0 && !h.drag_top {
			h.drag_top, h.drag_y = _scroll_offset(h) <= 0, 0
		}
		if h.drag_top {
			if phase & PHASE_CHANGED != 0 {
				h.drag_y += f64(send(NS.Float, ev, "scrollingDeltaY"))
				scroll_pull_notify(h, .Move, h.drag_y)
			} else if phase & (PHASE_ENDED | PHASE_CANCELLED) != 0 {
				h.drag_top = false
				scroll_pull_notify(h, phase & PHASE_ENDED != 0 ? .Up : .Cancel, h.drag_y)
			}
		}
	}
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(refresh_class)} // not the object's class: AppKit may subclass it (KVO)
	(proc "c" (^OBJC.objc_super, NS.SEL, NS.id))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, e)
}
