#+build linux:default
#+private
package nv

// Linux container backend: a holder (node_linux.odin) that is the border box, its child placed by
// the core, decorated through CSS, since GTK has no API for a widget's background: background,
// border and radius, no padding (the core's). It clips its child to the rounded inside of the
// border (GTK 4's overflow, GTK 3's NvHolder draw). Containers that look the same share one class
// ("nv-k<N>", css_rules.odin) in the theme's provider, which reloads only for a new decoration: a
// provider per widget restyled the whole window at every add and remove. One that draws nothing
// gets no class.

import "core:fmt"

// The classes by decoration; never removed (an app animating a Container's colour adds a rule per
// colour).
@(private = "file") g_container_rules: map[Container_Css]int

// Container_State.box on Linux: the class's index + 1, 0 for none.
@(private = "file")
container_class :: proc "contextless" (h: ^Container_State) -> int { return int(uintptr(h.box)) - 1 }

@(private)
_container_init :: proc(h: ^Container_State) {
	c := &h.container
	box := gx_holder_new()
	when NV_GTK != 3 {
		gtk_widget_set_overflow(box, .Hidden) // clips the child to the corners
	}
	g_object_set_data(box, "nv-container", h) // the holder reads the radius and border
	h.root = View(box)
	container_style(h)
	if c.child != nil do gx_box_append(box, (^GtkWidget)(c.child))
}

@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if .Color in parts do container_style(h) // the size is the core's
}

// Moves the box to its decoration's class, adding the rule the first time the decoration appears.
@(private = "file")
container_style :: proc(h: ^Container_State) {
	box := (^GtkWidget)(h.root)
	old := container_class(h)
	key, decorated := container_css_key(h.container)
	index := -1
	if decorated {
		found: bool
		index, found = g_container_rules[key]
		if !found {
			index = len(g_container_rules)
			g_container_rules[key] = index
			container_css_rule(&g_theme_linux.rules, index, key)
			theme_css_reload()
		}
	}
	if index == old do return
	if old >= 0 do gx_remove_css_class(box, fmt.ctprintf("nv-k%d", old))
	if index >= 0 do gx_add_css_class(box, fmt.ctprintf("nv-k%d", index))
	h.box = rawptr(uintptr(index + 1))
}
