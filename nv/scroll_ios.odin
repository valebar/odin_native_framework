#+build darwin:ios
#+private
package nv

// iOS Scroll backend: a UIScrollView with the child as its subview, in content coordinates; the
// core sets the content size and UIKit scrolls it, its NVScrollWatch delegate hearing the offset
// move (scroll_scrolled). With on_refresh an NVRefreshPan target on its pan recognizer follows a
// drag that began at the top (its translation) for the pull, while UIKit scrolls and bounces as
// usual. With hdrag or barrier an NVScrollTouch recognizer follows the first touch: barrier may
// take it as it goes down (recognized at once, along with the scroll view's pan, so the views
// under it hear nothing of it), and hdrag a drag sideways past the slop before the pan began
// (recognized then, alone: the views' touches are cancelled and the pan can't begin). There is no
// wheel: hwheel is never called, as Canvas.on_scroll isn't.

import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private = "file") pan_class:   NS.Class
@(private = "file") watch_class: NS.Class // NVScrollWatch
@(private = "file") touch_class: NS.Class // NVScrollTouch

// NVScrollTouch's own state, in its indexed ivars: UIKit may reset it after the Scroll is gone.
@(private = "file") Scroll_Touch :: struct {
	scroll:    Scroll_Handle,
	touch:     ^NS.Object, // the touch scroll_press follows (UIKit keeps it while it lasts); nil: none
	taken:     bool,       // by hdrag
	swallowed: bool,       // by barrier
}

// UIGestureRecognizerState
@(private = "file") GESTURE_BEGAN     :: 1
@(private = "file") GESTURE_CHANGED   :: 2
@(private = "file") GESTURE_ENDED     :: 3
@(private = "file") GESTURE_CANCELLED :: 4
@(private = "file") GESTURE_FAILED    :: 5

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
	w := scope_new_in(Scroll_Watch)
	w.h = h
	wcls := objc_class(&watch_class, "NVScrollWatch", "NSObject", {{"scrollViewDidScroll:", auto_cast scroll_watch, "v@:@"}}, {"UIScrollViewDelegate"})
	send(nil, sv, "setDelegate:", objc_own(objc_alloc_with_handle(wcls, w))) // weak
	objc_clear_delegate_on_dispose(sv)
	if h.scroll.hdrag != nil || h.scroll.barrier != nil {
		tcls := objc_class(&touch_class, "NVScrollTouch", "UIGestureRecognizer", {
			{"touchesBegan:withEvent:", auto_cast touch_began, "v@:@@"},
			{"touchesMoved:withEvent:", auto_cast touch_moved, "v@:@@"},
			{"touchesEnded:withEvent:", auto_cast touch_ended, "v@:@@"},
			{"touchesCancelled:withEvent:", auto_cast touch_cancelled, "v@:@@"},
			{"reset", auto_cast touch_reset, "v@:"},
			{"gestureRecognizer:shouldRecognizeSimultaneouslyWithGestureRecognizer:", auto_cast touch_simultaneous, "B@:@@"},
		}, {"UIGestureRecognizerDelegate"})
		obj := OBJC.class_createInstance(tcls, size_of(Scroll_Touch))
		(^Scroll_Touch)(OBJC.object_getIndexedIvars(obj))^ = {scroll = handle_of(h)}
		g := send(^NS.Object, (^NS.Object)(obj), "initWithTarget:action:", NS.id(nil), NS.SEL(nil))
		send(nil, g, "setDelaysTouchesEnded:", NS.BOOL(false)) // a tap's end goes on at once
		send(nil, g, "setDelegate:", g) // weak
		send(nil, sv, "addGestureRecognizer:", g)
		send(nil, g, "release") // the scroll view owns it
	}
}

@(private = "file")
touch_state :: #force_inline proc "c" (self: NS.id) -> ^Scroll_Touch {
	return (^Scroll_Touch)(OBJC.object_getIndexedIvars(self))
}

// A touch's point in the viewport: points from its top left.
@(private = "file")
touch_point :: proc "c" (h: ^Scroll_State, touch: ^NS.Object) -> [2]f64 {
	sv := (^NS.Object)(h.root)
	p := send(NS.Point, touch, "locationInView:", sv)
	o := send(NS.Point, sv, "contentOffset")
	return {f64(p.x - o.x), f64(p.y - o.y)}
}

// Every touch in the set but `keep` is none of the recognizer's.
@(private = "file")
touch_ignore :: proc "c" (g: ^NS.Object, touches, event, keep: ^NS.Object) {
	all := send(^NS.Array, touches, "allObjects")
	for i in 0 ..< send(NS.UInteger, all, "count") {
		t := send(^NS.Object, all, "objectAtIndex:", i)
		if t != keep do send(nil, g, "ignoreTouch:forEvent:", t, event)
	}
}

@(private = "file")
touch_began :: proc "c" (self: NS.id, cmd: NS.SEL, touches, event: NS.id) {
	objc_send_super_2(self, touch_class, cmd, touches, event)
	context = g_main_ctx
	g, p := (^NS.Object)(self), touch_state(self)
	if p.touch != nil {
		touch_ignore(g, (^NS.Object)(touches), (^NS.Object)(event), nil) // a second finger
		return
	}
	h := state(p.scroll)
	if h == nil {
		send(nil, g, "setState:", NS.Integer(GESTURE_FAILED))
		return
	}
	t := send(^NS.Object, (^NS.Object)(touches), "anyObject")
	touch_ignore(g, (^NS.Object)(touches), (^NS.Object)(event), t)
	callback_enter() // the recognizer stays while barrier pops its page
	defer callback_exit()
	at := touch_point(h, t)
	p.touch = t
	switch scroll_press(h, .Down, at.x, at.y) {
	case .Swallow:
		p.swallowed = true
		send(nil, g, "setState:", NS.Integer(GESTURE_BEGAN)) // the views under it get it cancelled, if at all
	case .Pass, .Take, .Held:
		send(nil, g, "setState:", NS.Integer(GESTURE_FAILED))
	case .Watch:
	}
}

@(private = "file")
touch_moved :: proc "c" (self: NS.id, cmd: NS.SEL, touches, event: NS.id) {
	objc_send_super_2(self, touch_class, cmd, touches, event)
	context = g_main_ctx
	g, p := (^NS.Object)(self), touch_state(self)
	if p.touch == nil || !send(NS.BOOL, (^NS.Object)(touches), "containsObject:", p.touch) do return
	if p.swallowed {
		send(nil, g, "setState:", NS.Integer(GESTURE_CHANGED))
		return
	}
	h := state(p.scroll)
	if h == nil do return
	callback_enter() // the pan stays while hdrag pops its page
	defer callback_exit()
	at := touch_point(h, p.touch)
	pan := send(^NS.Object, (^NS.Object)(h.root), "panGestureRecognizer")
	scrolling := send(NS.Integer, pan, "state")
	switch scroll_press(h, .Move, at.x, at.y, scrolled = scrolling == GESTURE_BEGAN || scrolling == GESTURE_CHANGED) {
	case .Pass:
		send(nil, g, "setState:", NS.Integer(GESTURE_FAILED))
	case .Take:
		p.taken = true
		send(nil, g, "setState:", NS.Integer(GESTURE_BEGAN)) // cancels the views' touches
		send(nil, pan, "setEnabled:", NS.BOOL(false)) // the scroll view's pan lets this touch go
		send(nil, pan, "setEnabled:", NS.BOOL(true))
	case .Held:
		send(nil, g, "setState:", NS.Integer(GESTURE_CHANGED))
	case .Watch, .Swallow:
	}
}

@(private = "file")
touch_ended :: proc "c" (self: NS.id, cmd: NS.SEL, touches, event: NS.id) {
	objc_send_super_2(self, touch_class, cmd, touches, event)
	context = g_main_ctx
	touch_end(self, (^NS.Object)(touches), false)
}

@(private = "file")
touch_cancelled :: proc "c" (self: NS.id, cmd: NS.SEL, touches, event: NS.id) {
	objc_send_super_2(self, touch_class, cmd, touches, event)
	context = g_main_ctx
	touch_end(self, (^NS.Object)(touches), true)
}

// The followed touch lifted or was taken away: hdrag hears of it if it had it.
@(private = "file")
touch_end :: proc(self: NS.id, touches: ^NS.Object, cancel: bool) {
	g, p := (^NS.Object)(self), touch_state(self)
	if p.touch == nil || !send(NS.BOOL, touches, "containsObject:", p.touch) do return
	held := p.taken || p.swallowed
	p.taken = false
	if h := state(p.scroll); h != nil {
		at := touch_point(h, p.touch)
		scroll_press(h, cancel ? .Cancel : .Up, at.x, at.y)
	}
	send(nil, g, "setState:", NS.Integer(!held ? GESTURE_FAILED : cancel ? GESTURE_CANCELLED : GESTURE_ENDED))
}

// After the gesture (also one UIKit ended: a cancel hdrag hasn't heard of yet).
@(private = "file")
touch_reset :: proc "c" (self: NS.id, cmd: NS.SEL) {
	context = g_main_ctx
	p := touch_state(self)
	if p.taken {
		if h := state(p.scroll); h != nil do scroll_press(h, .Cancel, 0, 0)
	}
	p^ = {scroll = p.scroll}
	objc_send_super(self, touch_class, cmd)
}

// A swallowed touch still scrolls (the scroll view's pan with it); an hdrag's doesn't.
@(private = "file")
touch_simultaneous :: proc "c" (self: NS.id, _: NS.SEL, _, other: NS.id) -> NS.BOOL {
	if !touch_state(self).swallowed do return false
	sv := send(^NS.Object, (^NS.Object)(self), "view")
	return NS.BOOL(sv != nil && (^NS.Object)(other) == send(^NS.Object, sv, "panGestureRecognizer"))
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	_holder_remove(h.root, old, old_scope)
	_holder_add(h.root, h.scroll.child)
}

@(private = "file")
refresh_pan :: proc "c" (self: NS.id, _: NS.SEL, g: NS.id) {
	h := objc_handle(self, Scroll_State)
	context = g_main_ctx
	r := (^NS.Object)(g)
	state := send(NS.Integer, r, "state")
	if state == GESTURE_BEGAN do h.drag_top = _scroll_offset(h) <= 0.5
	if !h.drag_top do return
	y := f64(send(NS.Point, r, "translationInView:", (^NS.Object)(h.root)).y)
	switch state {
	case GESTURE_BEGAN, GESTURE_CHANGED: scroll_pull_notify(h, .Move, y)
	case GESTURE_ENDED:                  scroll_pull_notify(h, .Up, y)
	case:                                scroll_pull_notify(h, .Cancel, y)
	}
	if state >= GESTURE_ENDED do h.drag_top = false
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
