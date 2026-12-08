#+build darwin:default
#+private
package nv

// The core's layout on macOS: a view's frame is set in its parent node's view, which is flipped
// (flex, container, overlay, layout, the content view), so the core's top-left rects apply as they
// are. The frame is the alignment rect's (a push button's bezel sits on the rect, its shadow
// outside), with the edges on whole backing pixels. A dialog body and a bar view are placed by
// their holders (dialog_macos.odin, nav_macos.odin).

import NS "core:sys/darwin/Foundation"

_view_place :: proc(v: View, r: Rect) {
	if dialog_body_place(v, r) || nav_bar_view_place(v, r) do return
	view := (^NS.Object)(v)
	frame := send(NS.Rect, view, "frameForAlignmentRect:", NS.Rect{{NS.Float(r.x), NS.Float(r.y)}, {NS.Float(r.w), NS.Float(r.h)}})
	send(nil, view, "setFrame:", macos_pixel_rect(frame))
}

// The intrinsic size, else (a view with none, or none on an axis) what its own constraints fit.
_view_measure :: proc(v: View) -> [2]f64 {
	view := (^NS.Object)(v)
	size := send(NS.Size, view, "intrinsicContentSize") // NSViewNoIntrinsicMetric: -1
	if size.width < 0 || size.height < 0 {
		fit := send(NS.Size, view, "fittingSize")
		if size.width < 0 do size.width = fit.width
		if size.height < 0 do size.height = fit.height
	}
	return {f64(size.width), f64(size.height)}
}

// `r` with its edges on the window's backing pixels.
macos_pixel_rect :: proc(r: NS.Rect) -> NS.Rect {
	scale := f64(send(NS.Float, g_macos.window, "backingScaleFactor"))
	return pixel_rect(r, scale > 0 ? scale : 2)
}

// A flipped NSView: the core's views that hold others (Row / Column, Container, the overlays,
// Layout). It doesn't autoresize its children: the core places each one whose rect changed.
@(private = "file") flipped_class: NS.Class

flipped_view_new :: proc() -> ^NS.Object {
	cls := objc_class(&flipped_class, "NVFlippedView", "NSView", {
		{"isFlipped", auto_cast canvas_yes, "B@:"},
	})
	v := send(^NS.Object, send(^NS.Object, (^NS.Object)(rawptr(cls)), "alloc"), "initWithFrame:", NS.Rect{}) // owned
	send(nil, v, "setAutoresizesSubviews:", NS.BOOL(false))
	return v
}
