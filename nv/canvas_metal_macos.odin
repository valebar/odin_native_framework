#+build darwin:default
#+private
package nv

// Canvas.metal on macOS: the canvas's root is a holder with two views over each other, an NSView
// hosting a CAMetalLayer and the NVCanvasView, whose drawing shows it wherever it paints nothing.
// The layer presents with the transaction that shows drawRect:'s drawing, so both belong together.

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"
import MTL "vendor:darwin/Metal"

@(private = "file") Metal_Canvas :: struct {
	layer:    ^NS.Object,
	drawable: ^NS.Object,  // this draw's, retained with its commands; nil when on_draw took none
	frame:    Metal_Frame, // commands and texture are the drawable's
}

@(private = "file") metal_root_class: NS.Class

// Puts the Metal view under `view`, both in a new root; without Metal the canvas stays as it is.
canvas_metal_init :: proc(h: ^Canvas_State, view: ^AK.View) {
	device := (^NS.Object)(MTL.CreateSystemDefaultDevice())
	if device == nil do return
	m := scope_new_in(Metal_Canvas)
	m.frame.device = objc_own(device)
	m.frame.queue = objc_own(send(^NS.Object, device, "newCommandQueue"))
	m.layer = objc_own(send(^NS.Object, send(^NS.Object, objc_class_object("CAMetalLayer"), "alloc"), "init"))
	send(nil, m.layer, "setDevice:", device)
	send(nil, m.layer, "setPixelFormat:", MTL.PixelFormat.BGRA8Unorm)
	send(nil, m.layer, "setPresentsWithTransaction:", NS.BOOL(true))
	space := CGColorSpaceCreateWithName(kCGColorSpaceSRGB) // else a wide screen shows the colours too strong
	send(nil, m.layer, "setColorspace:", rawptr(space))
	CGColorSpaceRelease(space)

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

_canvas_metal :: proc(h: ^Canvas_State) -> (f: Metal_Frame, ok: bool) {
	m := (^Metal_Canvas)((^Apple_Canvas)(h.extra).metal)
	if m == nil do return
	if m.drawable == nil {
		view := (^NS.Object)(h.view)
		window := send(^NS.Object, view, "window")
		if window == nil do return
		scale := send(NS.Float, window, "backingScaleFactor")
		bounds := send(NS.Rect, view, "bounds").size
		size := [2]int{int(f64(bounds.width * scale) + 0.5), int(f64(bounds.height * scale) + 0.5)}
		if size.x < 1 || size.y < 1 do return
		if size != {m.frame.width, m.frame.height} {
			m.frame.width, m.frame.height = size.x, size.y
			send(nil, m.layer, "setContentsScale:", scale)
			send(nil, m.layer, "setDrawableSize:", NS.Size{NS.Float(size.x), NS.Float(size.y)})
		}
		m.drawable = send(^NS.Object, m.layer, "nextDrawable") // nil when the last ones are still under way
		if m.drawable == nil do return
		m.frame.commands = send(rawptr, (^NS.Object)(m.frame.queue), "commandBuffer")
		m.frame.texture = send(rawptr, m.drawable, "texture")
		// on_draw may drain a pool of its own before the present.
		send(nil, m.drawable, "retain")
		send(nil, (^NS.Object)(m.frame.commands), "retain")
	}
	return m.frame, true
}

// After on_draw, inside drawRect:'s transaction and autorelease pool.
canvas_metal_present :: proc(h: ^Canvas_State) {
	m := (^Metal_Canvas)((^Apple_Canvas)(h.extra).metal)
	if m == nil || m.drawable == nil do return
	commands := (^NS.Object)(m.frame.commands)
	send(nil, commands, "commit")
	send(nil, commands, "waitUntilScheduled")
	send(nil, m.drawable, "present")
	send(nil, commands, "release")
	send(nil, m.drawable, "release")
	m.drawable = nil
}
