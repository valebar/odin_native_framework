#+build linux:default
#+private
package nv

// Linux label backend: a GtkLabel aligned by xalign (and its lines by justify; GTK mirrors both
// right to left), wrapping by words when asked, with the "title-4" style class for a heading and
// the style's class (theme_linux.odin) over it.

import "core:math"
import "core:strings"

@(private)
_label_init :: proc(h: ^Label_State) {
	l := h.label
	label := gx_label_new(strings.clone_to_cstring(l.text, context.temp_allocator))
	xalign := [Text_Align]f32{.Start = 0, .Center = 0.5, .End = 1}
	justify := [Text_Align]GtkJustification{.Start = .Left, .Center = .Center, .End = .Right}
	gtk_label_set_xalign(label, xalign[l.align])
	gtk_label_set_justify(label, justify[l.align])
	if l.wrap do gx_label_set_wrap(label) // the natural size stays the unbroken text's
	if l.heading do gx_add_css_class(label, "title-4")
	style_widget(label, l.style)

	h.root = View(label)
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do gtk_label_set_text((^GtkWidget)(h.root), strings.clone_to_cstring(h.label.text, context.temp_allocator))
}

// Whole px, rounded down: the lines never break wider than the frame GTK allocates.
@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	_, natural := gx_measure((^GtkWidget)(h.root), .Vertical, max(i32(math.floor(width + 1e-6)), 1))
	return f64(natural)
}
