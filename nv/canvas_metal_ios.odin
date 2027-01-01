#+build darwin:ios
#+private
package nv

// Canvas.metal on iOS: the canvas's root is a holder with two views over each other, a UIView whose
// layer is a CAMetalLayer and the NVCanvasView. The frames are in canvas_metal_darwin.odin.

import NS "core:sys/darwin/Foundation"

@(private = "file") metal_view_class: NS.Class

// Puts the Metal view under `view`, both in a new root; without Metal the canvas stays as it is.
canvas_metal_init :: proc(h: ^Canvas_State, view: ^UI_View) {
	cls := objc_class(&metal_view_class, "NVMetalView", "UIView", {}, class_methods = {{"layerClass", auto_cast metal_view_layer_class, "#@:"}})
	under := objc_own(send(^UI_View, (^NS.Object)(cls), "new"))
	m := metal_canvas_new(send(^NS.Object, under, "layer"))
	if m == nil do return
	root := objc_own(ui_view_new())
	if canvas_passive(h.canvas) do send(nil, root, "setUserInteractionEnabled:", NS.BOOL(false))
	send(nil, under, "setUserInteractionEnabled:", NS.BOOL(false))
	for v in ([2]^UI_View{under, view}) {
		send(nil, v, "setAutoresizingMask:", UI_VIEW_AUTORESIZING_FLEXIBLE_SIZE)
		ui_view_add_subview(root, v)
	}
	h.root = View(root)
	(^Apple_Canvas)(h.extra).metal = m
}

canvas_metal_scale :: proc(h: ^Canvas_State) -> NS.Float {
	return send(NS.Float, (^NS.Object)(h.view), "contentScaleFactor")
}

@(private = "file")
metal_view_layer_class :: proc "c" (_: NS.id, _: NS.SEL) -> NS.Class {
	return NS.Class(objc_class_object("CAMetalLayer"))
}
