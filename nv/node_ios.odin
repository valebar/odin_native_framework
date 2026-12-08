#+build darwin:ios
#+private
package nv

// The core's layout on iOS: a view's frame is set in its parent node's view (UIKit is top-left, so
// the core's rects apply as they are), as the alignment rect's frame with the edges on whole screen
// pixels. A page's root sits in a holder framed to the safe area (nav_ios.odin); a dialog body and a
// bar view are placed by their holders (dialog_ios.odin, nav_ios.odin).

import NS "core:sys/darwin/Foundation"

_view_place :: proc(v: View, r: Rect) {
	if dialog_body_place(v, r) || nav_bar_view_place(v, r) do return
	view := (^NS.Object)(v)
	frame := send(NS.Rect, view, "frameForAlignmentRect:", NS.Rect{{NS.Float(r.x), NS.Float(r.y)}, {NS.Float(r.w), NS.Float(r.h)}})
	send(nil, view, "setFrame:", ios_pixel_rect(frame))
}

// The intrinsic size, else (none on an axis) what the view fits from nothing.
_view_measure :: proc(v: View) -> [2]f64 {
	view := (^NS.Object)(v)
	size := send(NS.Size, view, "intrinsicContentSize") // UIViewNoIntrinsicMetric: -1
	if size.width < 0 || size.height < 0 {
		fit := send(NS.Size, view, "sizeThatFits:", NS.Size{})
		if size.width < 0 do size.width = fit.width
		if size.height < 0 do size.height = fit.height
	}
	return {f64(size.width), f64(size.height)}
}

// `r` with its edges on the screen's pixels.
ios_pixel_rect :: proc(r: NS.Rect) -> NS.Rect {
	scale := f64(send(NS.Float, send(^NS.Object, objc_class_object("UIScreen"), "mainScreen"), "scale"))
	return pixel_rect(r, scale > 0 ? scale : 3)
}

// A plain UIView for the core's views that hold others (Row / Column, Container, the overlays,
// Layout). It doesn't autoresize its children: the core places each one whose rect changed. Owned.
holder_view_new :: proc() -> ^UI_View {
	v := ui_view_new()
	send(nil, v, "setAutoresizesSubviews:", NS.BOOL(false))
	return v
}
