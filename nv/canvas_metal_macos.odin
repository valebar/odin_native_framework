#+build darwin:default
#+private
package nv

// Canvas.metal on macOS: the canvas's root is a holder with two views over each other, an NSView
// hosting a CAMetalLayer and the NVCanvasView, whose drawing shows it wherever it paints nothing.
// The frames are in canvas_metal_darwin.odin.

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

@(private = "file") metal_root_class: NS.Class

// Puts the Metal view under `view`, both in a new root; without Metal the canvas stays as it is.
canvas_metal_init :: proc(h: ^Canvas_State, view: ^AK.View) {
	m := metal_canvas_new(objc_own(send(^NS.Object, send(^NS.Object, objc_class_object("CAMetalLayer"), "alloc"), "init")))
	if m == nil do return
	frame := send(NS.Rect, view, "frame")
	// A passive canvas is never hit: not its root or the Metal view either.
	cls := objc_class(&metal_root_class, "NVMetalCanvasRoot", "NSView", {{"hitTest:", auto_cast canvas_hit_test, "@@:{CGPoint=dd}"}})
	root := objc_own(send(^AK.View, (^AK.View)(objc_alloc_with_handle(cls, h)), "initWithFrame:", frame))
	under := objc_own(AK.View.alloc()->initWithFrame(frame))
	send(nil, under, "setLayer:", m.layer) // before setWantsLayer: the view hosts it
	send(nil, under, "setWantsLayer:", NS.BOOL(true))
	for v in ([2]^AK.View{under, view}) {
		view_set_autoresizing(v, RESIZE_WIDTH | RESIZE_HEIGHT)
		send(nil, root, "addSubview:", v)
	}
	h.root = View(root)
	(^Apple_Canvas)(h.extra).metal = m
}

canvas_metal_scale :: proc(h: ^Canvas_State) -> NS.Float {
	return send(NS.Float, send(^NS.Object, (^NS.Object)(h.view), "window"), "backingScaleFactor")
}
