#+build linux:default
#+private
package nv

// Linux label backend: a GtkLabel aligned by xalign (and its lines by justify; GTK mirrors both
// right to left), wrapping by words when asked, with the "title-4" style class for a heading and
// the style's class (theme_linux.odin) over it. Letter spacing and a line height are Pango
// attributes on the label (GTK 3 has no CSS line-height; no style rule, so no CSS reload).

import "core:dynlib"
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
	label_spacing_attrs(label, l.style, l.wrap)

	h.root = View(label)
}

// Pango's letter spacing (between characters: the last one's is the end margin) and an absolute
// line height (`line_height` × the label's font size; Pango splits the leading evenly; 1.50 and
// up, looked up at run time). Nothing for a style without either. GTK 3 measures a label's height
// at its natural width, where Pango breaks a spaced line (a non-wrapping label's too: two lines
// high); an ellipsizing one keeps its line.
@(private = "file")
label_spacing_attrs :: proc(label: ^GtkWidget, s: Text_Style, wrap: bool) {
	if s.letter_spacing == 0 && s.line_height <= 0 do return
	@(static) line_height_new: proc "c" (height: i32) -> ^PangoAttribute
	@(static) looked: bool
	if !looked {
		looked = true
		if lib, ok := dynlib.load_library("libpango-1.0.so.0"); ok {
			if sym, found := dynlib.symbol_address(lib, "pango_attr_line_height_new_absolute"); found do line_height_new = auto_cast sym
		}
	}
	attrs := pango_attr_list_new()
	if s.letter_spacing != 0 {
		pango_attr_list_insert(attrs, pango_attr_letter_spacing_new(i32(math.round(s.letter_spacing * PANGO_SCALE))))
		if s.letter_spacing > 0 {
			gtk_widget_set_margin_end(label, i32(math.round(s.letter_spacing)))
			when NV_GTK == 3 do if !wrap do gtk_label_set_ellipsize(label, .End)
		}
	}
	if s.line_height > 0 && line_height_new != nil {
		size := s.size
		if size <= 0 {
			theme_css_flush() // the classes' font (GTK 3's .title-4)
			ctx := gtk_widget_get_pango_context(label)
			desc := pango_context_get_font_description(ctx)
			size = f64(pango_font_description_get_size(desc)) / PANGO_SCALE
			if !bool(pango_font_description_get_size_is_absolute(desc)) { // points, at the text scale's dpi
				dpi := pango_cairo_context_get_resolution(ctx)
				size *= (dpi > 0 ? dpi : 96) / 72
			}
		}
		pango_attr_list_insert(attrs, line_height_new(i32(math.round(s.line_height * size * PANGO_SCALE))))
	}
	gtk_label_set_attributes(label, attrs)
	pango_attr_list_unref(attrs)
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do gtk_label_set_text((^GtkWidget)(h.root), strings.clone_to_cstring(h.label.text, context.temp_allocator))
}

// Whole px, rounded down: the lines never break wider than the frame GTK allocates.
@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	theme_css_flush()
	_, natural := gx_measure((^GtkWidget)(h.root), .Vertical, max(i32(math.floor(width + 1e-6)), 1))
	return f64(natural)
}
