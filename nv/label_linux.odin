#+build linux:default
#+private
package nv

// Linux label backend: a GtkLabel aligned by xalign (and its lines by justify; GTK mirrors both
// right to left), wrapping by words when asked, with the "title-4" style class for a heading and
// the style's class (theme_linux.odin) over it. Letter spacing and a line height are Pango
// attributes on the label (GTK 3 has no CSS line-height; no style rule, so no CSS reload). The
// spans lead the text, each run's style as Pango attributes where it differs from the label's, so
// GTK measures them too. max_lines is GTK's lines with an end ellipsis; Pango limits the lines of
// each paragraph, so its "\n"s are line separators (U+2028), and the cut line runs on into the
// next one's text.

import "core:dynlib"
import "core:math"
import "core:strings"

@(private)
_label_init :: proc(h: ^Label_State) {
	l := h.label
	ends := make([]int, len(l.spans), context.temp_allocator)
	label := gx_label_new(label_gtk_text(l, ends))
	xalign := [Text_Align]f32{.Start = 0, .Center = 0.5, .End = 1}
	justify := [Text_Align]GtkJustification{.Start = .Left, .Center = .Center, .End = .Right}
	gtk_label_set_xalign(label, xalign[l.align])
	gtk_label_set_justify(label, justify[l.align])
	if l.wrap do gx_label_set_wrap(label) // the natural size stays the unbroken text's
	if l.wrap && l.max_lines > 0 {
		gtk_label_set_lines(label, i32(l.max_lines))
		gtk_label_set_ellipsize(label, .End)
	}
	if l.heading do gx_add_css_class(label, "title-4")
	style_widget(label, l.style)
	label_attrs(label, l, ends)

	h.root = View(label)
}

// The text GTK shows: the spans' then `text`, each span's end (bytes) in `ends`.
@(private = "file")
label_gtk_text :: proc(l: Label, ends: []int = nil) -> cstring {
	seps := l.wrap && l.max_lines > 0
	if len(l.spans) == 0 && !seps do return strings.clone_to_cstring(l.text, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	run :: proc(b: ^strings.Builder, s: string, seps: bool) {
		t := s
		if seps do t, _ = strings.replace_all(s, "\n", "\u2028", context.temp_allocator)
		strings.write_string(b, t)
	}
	for sp, i in l.spans {
		run(&b, sp.text, seps)
		if ends != nil do ends[i] = strings.builder_len(b)
	}
	run(&b, l.text, seps)
	return strings.to_cstring(&b)
}

// PangoAttribute's head (pango-attributes.h): the bytes it applies to.
@(private = "file")
Pango_Attr_Head :: struct {
	klass:                  rawptr,
	start_index, end_index: u32,
}

@(private = "file") PANGO_STYLE_NORMAL :: i32(0)

// What a style asks of Pango: the family, weight and slant as its CSS class (style_widget) picks
// them (0 / "": the class's), the size and the color (also the GTK 3 list's cells).
Pango_Style :: struct {
	family: string,
	weight: int,
	italic: bool,
	size:   f64,
	color:  Color,
}

pango_style_of :: proc(s: Text_Style) -> (p: Pango_Style) {
	p.italic, p.size, p.color = s.italic, s.size, s.color
	if f := s.font; f != nil {
		p.family = f.family
		if s.weight == .Default do p.weight = f.weight
		p.italic ||= f.italic
	}
	switch s.weight {
	case .Default:
	case .Regular:  p.weight = 400
	case .Medium:   p.weight = 500
	case .Semibold: p.weight = 600
	case .Bold:     p.weight = 700
	}
	return
}

// A colour channel as Pango's 16 bits.
pango_u16 :: proc(f: f32) -> u16 {
	return u16(clamp(f, 0, 1) * 65535 + 0.5)
}

// Pango's letter spacing (between characters: the last one's is the end margin) and an absolute
// line height (`line_height` × the label's font size; Pango splits the leading evenly; 1.50 and
// up, looked up at run time). Nothing for a style without either, nor spans. GTK 3 measures a
// label's height at its natural width, where Pango breaks a spaced line (a non-wrapping label's
// too: two lines high); an ellipsizing one keeps its line. Each span's run (to its end in `ends`)
// gets what its style changes.
@(private = "file")
label_attrs :: proc(label: ^GtkWidget, l: Label, ends: []int) {
	s := l.style
	if s.letter_spacing == 0 && s.line_height <= 0 && len(l.spans) == 0 do return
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
			when NV_GTK == 3 do if !l.wrap do gtk_label_set_ellipsize(label, .End)
		}
	}
	if s.line_height > 0 && line_height_new != nil {
		pango_attr_list_insert(attrs, line_height_new(i32(math.round(s.line_height * label_font_size(label, s) * PANGO_SCALE))))
	}
	// After the label's: of two attributes of a kind, Pango takes the later one.
	run_attr :: proc(attrs: ^PangoAttrList, a: ^PangoAttribute, start, end: int) {
		head := (^Pango_Attr_Head)(a)
		head.start_index, head.end_index = u32(start), u32(end)
		pango_attr_list_insert(attrs, a)
	}
	base := pango_style_of(s)
	for sp, i in l.spans {
		start, end := i > 0 ? ends[i - 1] : 0, ends[i]
		if start >= end do continue
		t := sp.style
		p := pango_style_of(t)
		if p.family != base.family && p.family != "" {
			run_attr(attrs, pango_attr_family_new(strings.clone_to_cstring(p.family, context.temp_allocator)), start, end)
		}
		if p.weight != base.weight && p.weight > 0 do run_attr(attrs, pango_attr_weight_new(i32(p.weight)), start, end)
		if p.italic != base.italic do run_attr(attrs, pango_attr_style_new(p.italic ? PANGO_STYLE_ITALIC : PANGO_STYLE_NORMAL), start, end)
		if p.size != base.size && p.size > 0 do run_attr(attrs, pango_attr_size_new_absolute(i32(p.size * PANGO_SCALE)), start, end)
		if p.color != base.color && p.color.a > 0 {
			run_attr(attrs, pango_attr_foreground_new(pango_u16(p.color.r), pango_u16(p.color.g), pango_u16(p.color.b)), start, end)
			run_attr(attrs, pango_attr_foreground_alpha_new(pango_u16(p.color.a)), start, end)
		}
		if t.letter_spacing != s.letter_spacing {
			run_attr(attrs, pango_attr_letter_spacing_new(i32(math.round(t.letter_spacing * PANGO_SCALE))), start, end)
		}
		if t.line_height > 0 && line_height_new != nil && (t.line_height != s.line_height || t.size != s.size) {
			size := t.size > 0 ? t.size : label_font_size(label, s)
			run_attr(attrs, line_height_new(i32(math.round(t.line_height * size * PANGO_SCALE))), start, end)
		}
	}
	gtk_label_set_attributes(label, attrs)
	pango_attr_list_unref(attrs)
}

// The style's size, else the label's classes' (GTK 3's .title-4), in px.
@(private = "file")
label_font_size :: proc(label: ^GtkWidget, s: Text_Style) -> f64 {
	if s.size > 0 do return s.size
	theme_css_flush()
	ctx := gtk_widget_get_pango_context(label)
	desc := pango_context_get_font_description(ctx)
	size := f64(pango_font_description_get_size(desc)) / PANGO_SCALE
	if !bool(pango_font_description_get_size_is_absolute(desc)) { // points, at the text scale's dpi
		dpi := pango_cairo_context_get_resolution(ctx)
		size *= (dpi > 0 ? dpi : 96) / 72
	}
	return size
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do gtk_label_set_text((^GtkWidget)(h.root), label_gtk_text(h.label))
}

// Whole px, rounded down: the lines never break wider than the frame GTK allocates.
@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	theme_css_flush()
	_, natural := gx_measure((^GtkWidget)(h.root), .Vertical, max(i32(math.floor(width + 1e-6)), 1))
	return f64(natural)
}
