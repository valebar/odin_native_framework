#+build linux:default
#+private
package nv

// Linux container backend: a holder (node_linux.odin) that is the border box, its child placed by
// the core, decorated through CSS, since GTK has no API for a widget's background: background,
// border and radius, no padding (the core's). It clips its child to the rounded inside of the
// border (GTK 4's overflow, GTK 3's NvHolder draw). Every container gets a class of its own
// ("nv-c<N>") and a GtkCssProvider added for the display (the per-widget provider API is
// deprecated); container_set_color reloads that provider.

import "core:fmt"
import "core:strings"

@(private) g_container_seq: int

// What the handle keeps per container (Container_State.box).
@(private) Linux_Container :: struct {
	provider: ^GtkCssProvider,
	seq:      int, // the number in the widget's "nv-c<N>" class
}

@(private)
_container_init :: proc(h: ^Container_State) {
	c := &h.container
	box := gx_holder_new()
	when NV_GTK != 3 {
		gtk_widget_set_overflow(box, .Hidden) // clips the child to the corners
	}
	g_object_set_data(box, "nv-container", h) // the holder reads the radius and border

	g_container_seq += 1
	lc := scope_new_in(Linux_Container)
	lc^ = {gtk_css_provider_new(), g_container_seq}
	scope_on_dispose(container_dispose, lc)
	gx_add_css_class(box, strings.clone_to_cstring(fmt.tprintf("nv-c%d", lc.seq), context.temp_allocator))
	gx_css_provider_add(lc.provider)
	h.box = lc
	h.root = View(box)
	container_load_css(h)

	if c.child != nil do gx_box_append(box, (^GtkWidget)(c.child))
}

// The provider stays on the display (and keeps its rule) until the container's scope dies.
@(private)
container_dispose :: proc(data: rawptr) {
	lc := (^Linux_Container)(data)
	gx_css_provider_remove(lc.provider)
	g_object_unref(lc.provider)
}

@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if .Color in parts do container_load_css(h) // the size is the core's
}

// Loads the container's decoration as the one rule of its provider (a reload replaces it).
@(private)
container_load_css :: proc(h: ^Container_State) {
	c := &h.container
	lc := (^Linux_Container)(h.box)
	rgba :: proc(col: Color) -> string {
		a := color_argb(col)
		return fmt.tprintf("rgba(%d, %d, %d, %.3f)", a >> 16 & 0xff, a >> 8 & 0xff, a & 0xff, clamp(col.a, 0, 1))
	}
	background := c.color.a > 0 ? rgba(c.color) : "transparent"
	border := c.border_width > 0 ? fmt.tprintf("%dpx solid %s", int(c.border_width + 0.5), rgba(c.border_color)) : "none"
	css := fmt.tprintf(".nv-c%d {{ background-color: %s; border: %s; border-radius: %dpx; }}", // fmt escapes braces doubled
		lc.seq, background, border, int(c.radius + 0.5))
	gx_css_load(lc.provider, strings.clone_to_cstring(css, context.temp_allocator))
}

