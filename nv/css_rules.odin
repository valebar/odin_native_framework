#+private
package nv

// A GTK Container's decoration as a CSS rule shared by every Container that looks the same
// (container_linux.odin). Plain Odin, so the tests run on every host.

import "core:fmt"
import "core:strings"

// What a Container's rule depends on; equal keys share one rule.
Container_Css :: struct {
	color:        Color,
	border_color: Color, // zero without a border
	border_width: int,   // px
	radius:       int,   // px
}

// The key for `c`; false for a Container that draws and clips nothing (no rule, no class).
container_css_key :: proc(c: Container) -> (key: Container_Css, decorated: bool) {
	key.border_width = int(c.border_width + 0.5)
	key.radius = int(c.radius + 0.5)
	if c.color.a > 0 do key.color = c.color
	if key.border_width > 0 do key.border_color = c.border_color
	return key, c.color.a > 0 || key.border_width > 0 || key.radius > 0
}

// Writes the rule for class "nv-k<index>".
container_css_rule :: proc(b: ^strings.Builder, index: int, k: Container_Css) {
	rgba :: proc(col: Color) -> string {
		a := color_argb(col)
		return fmt.tprintf("rgba(%d, %d, %d, %.3f)", a >> 16 & 0xff, a >> 8 & 0xff, a & 0xff, clamp(col.a, 0, 1))
	}
	background := k.color.a > 0 ? rgba(k.color) : "transparent"
	border := k.border_width > 0 ? fmt.tprintf("%dpx solid %s", k.border_width, rgba(k.border_color)) : "none"
	fmt.sbprintf(b, ".nv-k%d {{ background-color: %s; border: %s; border-radius: %dpx; }}\n", index, background, border, k.radius)
}
