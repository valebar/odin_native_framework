#+build-project-name nv
#+build !js
package nv

// GTK Containers share one CSS rule per decoration (css_rules.odin).

import "core:strings"
import "core:testing"

@(test)
test_container_css_undecorated :: proc(t: ^testing.T) {
	_, decorated := container_css_key({padding = {8, 8, 8, 8}, width = 40})
	testing.expect(t, !decorated, "padding and size draw nothing")
	_, decorated = container_css_key({border_color = {1, 0, 0, 1}})
	testing.expect(t, !decorated, "a border colour without a width draws nothing")
	_, decorated = container_css_key({radius = 4})
	testing.expect(t, decorated, "a radius clips the child")
}

@(test)
test_container_css_shared_key :: proc(t: ^testing.T) {
	a, _ := container_css_key({color = {0.2, 0.2, 0.2, 1}, radius = 8, padding = {4, 4, 4, 4}})
	b, _ := container_css_key({color = {0.2, 0.2, 0.2, 1}, radius = 7.6, width = 100, child = nil})
	testing.expect_value(t, a, b) // layout fields and sub-pixel radii don't split the rule
	c, _ := container_css_key({color = {0.2, 0.2, 0.2, 1}, radius = 8, border_color = {1, 1, 1, 1}})
	testing.expect_value(t, c, a) // the border colour only counts with a width
	d, _ := container_css_key({color = {0.2, 0.2, 0.2, 1}, radius = 8, border_width = 1, border_color = {1, 1, 1, 1}})
	testing.expect(t, d != a)
}

@(test)
test_container_css_rule :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	k, _ := container_css_key({color = {1, 0, 0, 0.5}, border_width = 1, border_color = {0, 0, 1, 1}, radius = 12})
	container_css_rule(&b, 3, k)
	testing.expect_value(t, strings.to_string(b),
		".nv-k3 { background-color: rgba(255, 0, 0, 0.500); border: 1px solid rgba(0, 0, 255, 1.000); border-radius: 12px; }\n")
	strings.builder_reset(&b)
	k, _ = container_css_key({radius = 6})
	container_css_rule(&b, 0, k)
	testing.expect_value(t, strings.to_string(b), ".nv-k0 { background-color: transparent; border: none; border-radius: 6px; }\n")
	free_all(context.temp_allocator)
}
