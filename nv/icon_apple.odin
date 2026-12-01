#+build darwin
#+private
package nv

// Icons SF Symbols has no counterpart for (Material's hub), drawn from Material's 24-unit path
// (svg_path.odin) into a template image, so AppKit and UIKit tint it as they tint the symbols:
// CoreGraphics fills the path into a bitmap at `scale` pixels a point, and the image wraps it
// (an NSImage marked as a template on macOS, a UIImage in template rendering mode on iOS).

import NS "core:sys/darwin/Foundation"

foreign import cg_icon "system:CoreGraphics.framework"

@(default_calling_convention = "c")
foreign cg_icon {
	CGBitmapContextCreate      :: proc(data: rawptr, width, height, bits_per_component, bytes_per_row: uint, space: CGColorSpaceRef, info: u32) -> CGContextRef ---
	CGBitmapContextCreateImage :: proc(c: CGContextRef) -> CGImageRef ---
	CGContextRelease           :: proc(c: CGContextRef) ---
	CGContextAddCurveToPoint   :: proc(c: CGContextRef, c1x, c1y, c2x, c2y, x, y: NS.Float) ---
}

CG_IMAGE_ALPHA_PREMULTIPLIED_LAST :: u32(1) // kCGImageAlphaPremultipliedLast

// The path filled black (the template's shape) on a `points` square; nil when it can't be drawn.
// The caller releases it (CGImageRelease).
cg_icon_image :: proc(d: string, points, scale: f64) -> CGImageRef {
	px := uint(points * scale + 0.5)
	if d == "" || px == 0 do return nil
	space := CGColorSpaceCreateDeviceRGB()
	defer CGColorSpaceRelease(space)
	ctx := CGBitmapContextCreate(nil, px, px, 8, 0, space, CG_IMAGE_ALPHA_PREMULTIPLIED_LAST)
	if ctx == nil do return nil
	defer CGContextRelease(ctx)
	// A bitmap context's origin is bottom-left: flip it, then scale the 24-unit grid to the pixels.
	k := NS.Float(f64(px) / 24)
	CGContextTranslateCTM(ctx, 0, NS.Float(px))
	CGContextScaleCTM(ctx, k, -k)
	CGContextSetRGBFillColor(ctx, 0, 0, 0, 1)
	CGContextBeginPath(ctx)
	svg_path_replay(d, {
		user     = rawptr(ctx),
		move_to  = proc(user: rawptr, x, y: f32) { CGContextMoveToPoint(CGContextRef(user), NS.Float(x), NS.Float(y)) },
		line_to  = proc(user: rawptr, x, y: f32) { CGContextAddLineToPoint(CGContextRef(user), NS.Float(x), NS.Float(y)) },
		cubic_to = proc(user: rawptr, c1x, c1y, c2x, c2y, x, y: f32) {
			CGContextAddCurveToPoint(CGContextRef(user), NS.Float(c1x), NS.Float(c1y), NS.Float(c2x), NS.Float(c2y), NS.Float(x), NS.Float(y))
		},
		close    = proc(user: rawptr) { CGContextClosePath(CGContextRef(user)) },
	})
	CGContextFillPath(ctx)
	return CGBitmapContextCreateImage(ctx)
}

// The bar's or a tab's image for `icon`: its SF Symbol, else Material's path as a template image
// `points` high; nil for none. Autoreleased.
apple_icon_image :: proc(icon: Icon, description: ^NS.String, points: f64) -> ^NS.Object {
	if name := sf_symbol_names[icon]; name != "" {
		when IS_IOS {
			return send(^NS.Object, objc_class_object("UIImage"), "systemImageNamed:", ns_string(name))
		} else {
			return send(^NS.Object, objc_class_object("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", ns_string(name), description)
		}
	}
	scale := 3.0 // a phone's or a Retina display's pixels, and then some
	image := cg_icon_image(material_icon_paths[icon], points, scale)
	if image == nil do return nil
	defer CGImageRelease(image)
	when IS_IOS {
		img := send(^NS.Object, objc_class_object("UIImage"), "imageWithCGImage:scale:orientation:", image, NS.Float(scale), NS.Integer(0))
		return send(^NS.Object, img, "imageWithRenderingMode:", NS.Integer(2)) // UIImageRenderingModeAlwaysTemplate
	} else {
		alloc := send(^NS.Object, objc_class_object("NSImage"), "alloc")
		img := send(^NS.Object, alloc, "initWithCGImage:size:", image, NS.Size{NS.Float(points), NS.Float(points)})
		send(nil, img, "setTemplate:", NS.BOOL(true))
		if description != nil do send(nil, img, "setAccessibilityDescription:", description)
		send(nil, img, "autorelease")
		return img
	}
}
