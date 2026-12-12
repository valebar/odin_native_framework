#+build-project-name nv
#+build windows
package nv

import "core:testing"
import win "core:sys/windows"

// A translucent container's GDI brush is its fill over what is behind it, not the fill's RGB.
@(test)
test_container_blend_colorref :: proc(t: ^testing.T) {
	white, dark := win.RGB(255, 255, 255), win.RGB(0x30, 0x30, 0x30)
	testing.expect_value(t, blend_colorref({0, 0, 0, 0.26}, white), win.RGB(189, 189, 189))
	testing.expect_value(t, blend_colorref({0, 0, 0, 0.26}, dark), win.RGB(36, 36, 36))
	testing.expect_value(t, blend_colorref({1, 0, 0, 1}, white), win.RGB(255, 0, 0))
	testing.expect_value(t, blend_colorref({1, 0, 0, 0}, dark), dark)
	testing.expect_value(t, blend_colorref({0, 0, 1, 0.5}, win.RGB(255, 0, 0)), win.RGB(127, 0, 128))
}
