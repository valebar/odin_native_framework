#+build !darwin
#+private
package nv

// Canvas.metal is macOS's and iOS's (canvas_metal_darwin.odin): never ok here.
_canvas_metal :: proc(h: ^Canvas_State) -> (f: Metal_Frame, ok: bool) { return }
