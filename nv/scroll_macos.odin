#+build darwin:default
#+private
package nv

// macOS Scroll backend: an NSScrollView whose document view is a flipped holder with the child,
// sized to the content by the core; AppKit scrolls it, and an NVScrollWatch hears its clip view's
// bounds move (scroll_scrolled). With on_refresh, hwheel, hdrag or barrier it is an NVScroll:
// its scrollWheel: follows a touchpad scroll that began at the top (its phases, not the
// momentum's) for the pull and gives a sideways one (momentum too) to hwheel, letting AppKit
// scroll and rubber-band the rest; the window's sendEvent: shows it the left button's press first
// (scroll_mouse_event): barrier may swallow it, and a drag sideways past the slop may go to hdrag,
// the view under it letting go outside itself. A control that tracks the mouse itself (a button,
// a field) takes its drag from the queue, past the window: no hdrag from those.

import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"
import AK "vendor:darwin/AppKit"

@(private = "file") hook_class:  NS.Class // NVScroll
@(private = "file") watch_class: NS.Class // NVScrollWatch

_scroll_init :: proc(h: ^Scroll_State) {
	s := &h.scroll
	sv: ^NS.Object
	if s.on_refresh != nil || s.hwheel != nil || s.hdrag != nil || s.barrier != nil {
		cls := objc_class(&hook_class, "NVScroll", "NSScrollView", {{"scrollWheel:", auto_cast scroll_wheel, "v@:@"}})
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

	w := scope_new_in(Scroll_Watch)
	w.h = h
	wcls := objc_class(&watch_class, "NVScrollWatch", "NSObject", {{"nvScrolled:", auto_cast scroll_watch, "v@:@"}})
	watch := objc_own(objc_alloc_with_handle(wcls, w))
	clip := send(^NS.Object, sv, "contentView")
	send(nil, clip, "setPostsBoundsChangedNotifications:", NS.BOOL(true))
	center := send(^NS.Object, objc_class_object("NSNotificationCenter"), "defaultCenter")
	send(nil, center, "addObserver:selector:name:object:", watch, OBJC.sel_registerName("nvScrolled:"), ns_string("NSViewBoundsDidChangeNotification"), clip)
	scope_on_dispose(proc(data: rawptr) {
		center := send(^NS.Object, objc_class_object("NSNotificationCenter"), "defaultCenter")
		send(nil, center, "removeObserver:", (^NS.Object)(data))
	}, rawptr(watch))
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	_holder_remove(View(h.native), old, old_scope)
	_holder_add(View(h.native), h.scroll.child)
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

// The pull's, then hwheel's: scrollingDeltaX is positive when the content should move right, the
// opposite of Canvas.on_scroll's dx; without precise deltas (a mouse wheel) it counts lines.
@(private = "file")
scroll_wheel :: proc "c" (self: NS.id, cmd: NS.SEL, e: NS.id) {
	h := objc_handle(self, Scroll_State)
	context = g_main_ctx
	ev := (^NS.Object)(e)
	taken := false
	{
		callback_enter() // h stays while the pull's callback pops its page
		defer callback_exit()
		if h.scroll.on_refresh != nil do refresh_wheel(h, ev)
		dx, dy := f64(send(NS.Float, ev, "scrollingDeltaX")), f64(send(NS.Float, ev, "scrollingDeltaY"))
		if h.scroll.hwheel != nil && abs(dx) > abs(dy) {
			if !send(NS.BOOL, ev, "hasPreciseScrollingDeltas") do dx *= SCROLL_LINE
			p := scroll_event_point(h, ev)
			taken = scroll_hwheel_notify(h, p.x, p.y, -dx)
		}
	}
	if !taken do objc_send_super_1(self, hook_class, cmd, e)
}

// scrollingDeltaY is positive towards the top whichever way the user scrolls; drag_y adds it up.
@(private = "file")
refresh_wheel :: proc(h: ^Scroll_State, ev: ^NS.Object) {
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
}

// The event's point in the viewport: points from its top left (the clip view is flipped, as the
// document view is).
@(private = "file")
scroll_event_point :: proc "c" (h: ^Scroll_State, e: ^NS.Object) -> [2]f64 {
	clip := send(^NS.Object, (^NS.Object)(h.root), "contentView")
	p := send(NS.Point, clip, "convertPoint:fromView:", send(NS.Point, e, "locationInWindow"), NS.id(nil))
	b := send(NS.Rect, clip, "bounds")
	return {f64(p.x - b.origin.x), f64(p.y - b.origin.y)}
}

// NSEventType
@(private = "file") LEFT_MOUSE_DOWN    :: 1
@(private = "file") LEFT_MOUSE_UP      :: 2
@(private = "file") LEFT_MOUSE_DRAGGED :: 6

// The left button's press that went down in an NVScroll with hdrag or barrier, while scroll_press
// follows it.
@(private = "file") g_press: struct {
	scroll: Scroll_Handle, // zero: none
	held:   bool,          // the barrier's or hdrag's: AppKit sees none of it (also once the Scroll is gone)
}

// Called by the window's sendEvent: with every event first; true: a Scroll's barrier or hdrag took
// it, so AppKit never sees it. Only in the key window: the click that activates it is AppKit's.
@(private)
scroll_mouse_event :: proc(win, e: ^NS.Object) -> bool {
	if hook_class == nil do return false // no NVScroll yet
	switch send(NS.UInteger, e, "type") {
	case LEFT_MOUSE_DOWN:
		if g_press.scroll != {} do scroll_press_end(nil, .Cancel) // its release went elsewhere (a modal loop)
		if !send(NS.BOOL, win, "isKeyWindow") do return false
		h := scroll_under(win, e)
		if h == nil || (h.scroll.barrier == nil && h.scroll.hdrag == nil) do return false
		at := scroll_event_point(h, e)
		sh := handle_of(h) // h may go with the page barrier pops
		switch scroll_press(h, .Down, at.x, at.y) {
		case .Swallow:
			g_press = {scroll = sh, held = true}
			return true
		case .Watch:
			g_press = {scroll = sh}
		case .Pass, .Take, .Held:
		}
	case LEFT_MOUSE_DRAGGED:
		if g_press.scroll == {} do return false
		h := state(g_press.scroll)
		if h == nil do return g_press.held
		p := scroll_event_point(h, e)
		switch scroll_press(h, .Move, p.x, p.y) {
		case .Pass:
			g_press = {}
		case .Take:
			g_press.held = true
			scroll_press_release(win, e)
			return true
		case .Swallow, .Held:
			return true
		case .Watch:
		}
	case LEFT_MOUSE_UP:
		if g_press.scroll == {} do return false
		held := g_press.held
		scroll_press_end(e, .Up)
		return held
	}
	return false
}

// The followed press is over: released at e's point, or cancelled (e nil).
@(private = "file")
scroll_press_end :: proc(e: ^NS.Object, kind: Pointer) {
	press := g_press
	g_press = {}
	h := state(press.scroll)
	if h == nil do return
	p := e != nil ? scroll_event_point(h, e) : {}
	scroll_press(h, kind, p.x, p.y)
}

// hdrag took the press: the view it went to gets a release far outside itself (no tap, no
// highlight), and nothing more of it; a canvas hears Cancel (g_press_taken).
@(private = "file")
scroll_press_release :: proc(win, e: ^NS.Object) {
	up := send(^NS.Object, objc_class_object("NSEvent"), "mouseEventWithType:location:modifierFlags:timestamp:windowNumber:context:eventNumber:clickCount:pressure:",
		NS.UInteger(LEFT_MOUSE_UP), NS.Point{-1e5, -1e5}, NS.UInteger(0), send(f64, e, "timestamp"), send(NS.Integer, win, "windowNumber"),
		NS.id(nil), send(NS.Integer, e, "eventNumber"), NS.Integer(1), f32(0))
	if up == nil do return
	g_press_taken = true
	defer g_press_taken = false
	window_send_super(win, up)
}

// While scroll_press_release's mouse-up is dispatched: the press was taken, not released.
g_press_taken: bool

// The innermost NVScroll whose content (not its scroller) is under the event, else nil.
@(private = "file")
scroll_under :: proc(win, e: ^NS.Object) -> ^Scroll_State {
	cv := send(^NS.Object, win, "contentView")
	if cv == nil do return nil
	loc := send(NS.Point, e, "locationInWindow")
	if sup := send(^NS.Object, cv, "superview"); sup != nil do loc = send(NS.Point, sup, "convertPoint:fromView:", loc, NS.id(nil))
	child: ^NS.Object
	for v := send(^NS.Object, cv, "hitTest:", loc); v != nil; v = send(^NS.Object, v, "superview") {
		if send(NS.BOOL, v, "isKindOfClass:", hook_class) {
			if child != send(^NS.Object, v, "contentView") do return nil
			return objc_handle(v, Scroll_State)
		}
		child = v
	}
	return nil
}
