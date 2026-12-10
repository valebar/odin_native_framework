#+build darwin:default
#+private
package nv

// macOS image backend: a layer-backed NSView subclass, NVImageView, registered at runtime, whose
// updateLayer hands the CGImage to its CALayer (NSImageView has no aspect-fill mode; a layer's
// contentsGravity has all three fits). Core Animation scales and composites it, the view clips a
// Cover; the core places it at its natural size (image_natural_size). drawRect: draws the same
// for an offscreen render (cacheDisplayInRect:, automation_png), which skips the layer.

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

foreign import quartzcore "system:QuartzCore.framework"

@(default_calling_convention = "c", private)
foreign quartzcore {
	kCAGravityResizeAspect:     ^NS.String
	kCAGravityResizeAspectFill: ^NS.String
	kCAGravityResize:           ^NS.String
	kCAFilterTrilinear:         ^NS.String
}

@(private) image_class: NS.Class

@(private)
_image_init :: proc(h: ^Image_State) {
	cls := objc_class(&image_class, "NVImageView", "NSView", {
		{"wantsUpdateLayer", auto_cast canvas_yes, "B@:"},
		{"updateLayer", auto_cast image_update_layer, "v@:"},
		{"drawRect:", auto_cast image_draw_rect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}"},
		{"isFlipped", auto_cast canvas_yes, "B@:"},
	})
	obj := objc_alloc_with_handle(cls, h)
	view := objc_own(send(^AK.View, (^AK.View)(obj), "initWithFrame:", NS.Rect{}))
	send(nil, view, "setWantsLayer:", NS.BOOL(true))
	// updateLayer on every setNeedsDisplay:, never drawRect:
	send(nil, view, "setLayerContentsRedrawPolicy:", NS.Integer(1)) // NSViewLayerContentsRedrawOnSetNeedsDisplay

	h.root = View(view)
	h.view = view
}

@(private)
_image_set_bitmap :: proc(h: ^Image_State) {
	view := (^AK.View)(h.view)
	send(nil, view, "setNeedsDisplay:", NS.BOOL(true))
}

@(private)
image_update_layer :: proc "c" (self: NS.id, _: NS.SEL) {
	h := objc_handle(self, Image_State)
	layer := send(^NS.Object, (^NS.Object)(self), "layer")
	if layer == nil do return
	gravity: ^NS.String
	switch h.image.fit {
	case .Contain: gravity = kCAGravityResizeAspect
	case .Cover:   gravity = kCAGravityResizeAspectFill
	case .Fill:    gravity = kCAGravityResize
	}
	send(nil, layer, "setContentsGravity:", gravity)
	send(nil, layer, "setMasksToBounds:", NS.BOOL(true))
	send(nil, layer, "setMinificationFilter:", kCAFilterTrilinear) // mipmaps: a large photo shown small doesn't alias
	send(nil, layer, "setContents:", h.bitmap != nil ? NS.id(h.bitmap.native) : NS.id(nil))
}

@(private)
image_draw_rect :: proc "c" (self: NS.id, _: NS.SEL, _: NS.Rect) {
	h := objc_handle(self, Image_State)
	if h.bitmap == nil do return
	context = h.ctx
	gc := send(^Graphics_Context, Graphics_Context, "currentContext")
	bounds := send(NS.Rect, (^NS.Object)(self), "bounds")
	r := image_fit_rect(h.image.fit, h.bitmap, f64(bounds.size.width), f64(bounds.size.height))
	p := Painter{native = send(rawptr, gc, "CGContext")}
	_draw_image(&p, h.bitmap, r[0], r[1], r[2], r[3], true, 1)
}
