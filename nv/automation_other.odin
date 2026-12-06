#+build darwin:ios, linux, js
#+private
package nv

// Automation lists nothing here (automation.odin: macOS and Windows only).

import "base:runtime"

_auto_window :: proc() -> [4]f64 { return {} }
_auto_rect :: proc(v: View) -> ([4]f64, bool) { return {}, false }
_auto_hit :: proc(x, y: f64, click: bool) -> View { return nil }
_auto_within :: proc(inner, outer: View) -> bool { return false }
_auto_parent :: proc(v: View) -> View { return nil }
_auto_chrome :: proc(out: ^[dynamic]Auto_Element, allocator: runtime.Allocator) {}
_auto_chrome_tap :: proc(v: View) -> bool { return false }
_auto_focused :: proc() -> View { return nil }
_auto_png :: proc(scale: f64, allocator: runtime.Allocator) -> ([]u8, int, int, bool) { return nil, 0, 0, false }
