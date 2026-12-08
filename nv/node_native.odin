#+build linux, windows, darwin:ios
#+private
package nv

// The backends' side of the core layout until each one switches (design-fixes-plan 3d): nothing
// placed, nothing measured, since Backend.core_layout is still false.

_view_place :: proc(v: View, r: Rect) {}

_view_measure :: proc(v: View) -> [2]f64 {
	return {}
}
