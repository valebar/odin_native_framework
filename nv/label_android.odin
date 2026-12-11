#+build linux:android
#+private
package nv

// Android label backend: a TextView, 20sp bold as a heading, 16sp otherwise, changed by the style
// (android_style_text, theme_android.odin). Without `wrap` it doesn't wrap (horizontal scrolling):
// a line per "\n", as elsewhere, since the core sizes it by its unwrapped lines. With `wrap` it
// breaks lines at its frame's width, and _label_measure_wrapped measures it at a width. Letter
// spacing is in ems of the text size, plus as much end padding, since Paint spaces between
// characters only; a line height is NvText's span (every line that high, in proportion) without
// the font padding.

import "core:math"

@(private = "file") GRAVITY_TOP :: 0x30
@(private = "file") GRAVITY_START :: 0x00800003
@(private = "file") GRAVITY_END :: 0x00800005
@(private = "file") GRAVITY_CENTER_HORIZONTAL :: 0x01

@(private)
_label_init :: proc(h: ^Label_State) {
	env := g_android.env

	tv := text_view_new(env, g_android.activity)
	size := h.label.style.size > 0 ? h.label.style.size : (h.label.heading ? 20 : 16) // sp
	android_style_text(env, tv, h.label.style, size, h.label.heading)
	if ls := h.label.style.letter_spacing; ls != 0 {
		text_view_set_letter_spacing(env, tv, f32(ls / size))
		if ls > 0 do view_set_padding(env, tv, 0, 0, android_dp(ls), 0)
	}
	if h.label.style.line_height > 0 do text_view_set_include_font_padding(env, tv, false)
	if !h.label.wrap do text_view_set_horizontally_scrolling(env, tv, true)
	align := [Text_Align]int{.Start = GRAVITY_START, .Center = GRAVITY_CENTER_HORIZONTAL, .End = GRAVITY_END}
	text_view_set_gravity(env, tv, GRAVITY_TOP | align[h.label.align])

	h.root = View(android_own_ref(env, tv))
	jni_delete_local_ref(env, tv)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text not_in parts do return
	if lh := h.label.style.line_height; lh > 0 {
		env := g_android.env
		px := f64(text_view_get_text_size(env, jobject(h.root))) // the sp size in px, the font scale included
		nv_text_set_text(env, jobject(h.root), h.label.text, int(math.round(lh * px)))
		return
	}
	text_view_set_text(g_android.env, jobject(h.root), h.label.text)
}

// Measured at exactly `width`, rounded down: the placed frame is that or a pixel wider.
@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	env := g_android.env
	EXACTLY :: 1 << 30
	d := android_density()
	w := clamp(int(math.floor(width * d + 1e-6)), 0, EXACTLY - 1)
	view_measure(env, jobject(h.root), int(i32(u32(EXACTLY | w))), 0) // height UNSPECIFIED
	return f64(view_get_measured_height(env, jobject(h.root))) / d
}
