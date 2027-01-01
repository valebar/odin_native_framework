#+build !darwin:default
#+private
package nv

// Canvas.metal is macOS's (canvas_metal_macos.odin): never ok here.
_canvas_metal :: proc(h: ^Canvas_State) -> (f: Metal_Frame, ok: bool) { return }
