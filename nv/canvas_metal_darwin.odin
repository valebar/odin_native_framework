#+build darwin
#+private
package nv

// Canvas.metal's layer and frames on macOS and iOS; the views are in canvas_metal_macos.odin and
// canvas_metal_ios.odin. The layer presents with the transaction that shows drawRect:'s drawing,
// so both belong together.

import NS "core:sys/darwin/Foundation"
import MTL "vendor:darwin/Metal"

Metal_Canvas :: struct {
	layer:    ^NS.Object,
	drawable: ^NS.Object,  // this draw's, retained with its commands; nil when on_draw took none
	frame:    Metal_Frame, // commands and texture are the drawable's
}

// Sets up the CAMetalLayer a view hosts; nil without Metal.
metal_canvas_new :: proc(layer: ^NS.Object) -> ^Metal_Canvas {
	device := (^NS.Object)(MTL.CreateSystemDefaultDevice())
	if device == nil do return nil
	m := scope_new_in(Metal_Canvas)
	m.frame.device = objc_own(device)
	m.frame.queue = objc_own(send(^NS.Object, device, "newCommandQueue"))
	m.layer = layer
	send(nil, m.layer, "setDevice:", device)
	send(nil, m.layer, "setPixelFormat:", MTL.PixelFormat.BGRA8Unorm)
	send(nil, m.layer, "setPresentsWithTransaction:", NS.BOOL(true))
	space := CGColorSpaceCreateWithName(kCGColorSpaceSRGB) // else a wide screen shows the colours too strong
	send(nil, m.layer, "setColorspace:", rawptr(space))
	CGColorSpaceRelease(space)
	return m
}

_canvas_metal :: proc(h: ^Canvas_State) -> (f: Metal_Frame, ok: bool) {
	m := (^Apple_Canvas)(h.extra).metal
	if m == nil do return
	if m.drawable == nil {
		view := (^NS.Object)(h.view)
		if send(^NS.Object, view, "window") == nil do return
		scale := canvas_metal_scale(h)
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
	m := (^Apple_Canvas)(h.extra).metal
	if m == nil || m.drawable == nil do return
	commands := (^NS.Object)(m.frame.commands)
	send(nil, commands, "commit")
	send(nil, commands, "waitUntilScheduled")
	send(nil, m.drawable, "present")
	send(nil, commands, "release")
	send(nil, m.drawable, "release")
	m.drawable = nil
}
