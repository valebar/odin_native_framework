#+build linux:android
#+private
package nv

// Android label backend: a TextView, 20sp bold as a heading, 16sp otherwise, changed by the style
// (android_style_text, theme_android.odin). Without `wrap` it doesn't wrap (horizontal scrolling):
// a line per "\n", as elsewhere, since the core sizes it by its unwrapped lines. With `wrap` it
// breaks lines at its frame's width, and _label_measure_wrapped measures it at a width. Letter
// spacing is in ems of the text size, plus as much end padding, since Paint spaces between
// characters only; a line height is NvText's span (every line that high, in proportion) without
// the font padding. `max_lines` is setMaxLines with an end ellipsis; `spans` are runs before the
// text in a SpannableString (size, typeface and color spans), so the TextView measures them too.

import "core:math"

@(private = "file") GRAVITY_TOP :: 0x30
@(private = "file") GRAVITY_START :: 0x00800003
@(private = "file") GRAVITY_END :: 0x00800005
@(private = "file") GRAVITY_CENTER_HORIZONTAL :: 0x01

@(private)
_label_init :: proc(h: ^Label_State) {
	env := g_android.env

	tv := text_view_new(env, g_android.activity)
	size := label_text_size(h) // sp
	android_style_text(env, tv, h.label.style, size, h.label.heading)
	if ls := h.label.style.letter_spacing; ls != 0 {
		text_view_set_letter_spacing(env, tv, f32(ls / size))
		if ls > 0 do view_set_padding(env, tv, 0, 0, android_dp(ls), 0)
	}
	if h.label.style.line_height > 0 do text_view_set_include_font_padding(env, tv, false)
	if !h.label.wrap do text_view_set_horizontally_scrolling(env, tv, true)
	if h.label.wrap && h.label.max_lines > 0 {
		@(static) end: jobject // TruncateAt.END, a global ref for the process
		if end == nil {
			local := text_utils_truncate_at_value_of(env, "END")
			end = jni_new_global_ref(env, local)
			jni_delete_local_ref(env, local)
		}
		text_view_set_max_lines(env, tv, h.label.max_lines)
		text_view_set_ellipsize(env, tv, end)
	}
	align := [Text_Align]int{.Start = GRAVITY_START, .Center = GRAVITY_CENTER_HORIZONTAL, .End = GRAVITY_END}
	text_view_set_gravity(env, tv, GRAVITY_TOP | align[h.label.align])

	h.root = View(android_own_ref(env, tv))
	jni_delete_local_ref(env, tv)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text not_in parts do return
	env := g_android.env
	tv := jobject(h.root)
	height := 0 // NvText's line height, px
	if lh := h.label.style.line_height; lh > 0 {
		px := f64(text_view_get_text_size(env, tv)) // the sp size in px, the font scale included
		height = int(math.round(lh * px))
	}
	if len(h.label.spans) == 0 {
		if height > 0 do nv_text_set_text(env, tv, h.label.text, height)
		else do text_view_set_text(env, tv, h.label.text)
		return
	}
	str := label_runs(env, h)
	defer jni_delete_local_ref(env, str)
	if height > 0 do jni_call_void(env, nil, &jm_nv_text_set_text, jv_obj(tv), jv_obj(str), jv_int(height))
	else do jni_call_void(env, tv, &jm_text_view_set_text, jv_obj(str))
}

// The style's size, else the default's (a heading's or a label's), in sp.
@(private = "file")
label_text_size :: proc "contextless" (h: ^Label_State) -> f64 {
	return h.label.style.size > 0 ? h.label.style.size : (h.label.heading ? 20 : 16)
}

// The spans then the text, a SpannableString (a local ref): each span's run in its size (relative
// to the label's, so sp), typeface and color where it sets them.
@(private = "file")
label_runs :: proc(env: JNI_Env, h: ^Label_State) -> jobject {
	l := &h.label
	str := spannable_string_new(env, label_full_text(h, context.temp_allocator))
	size := label_text_size(h)
	at := 0 // UTF-16 units
	for sp in l.spans {
		n := android_utf16_len(sp.text)
		if n == 0 do continue
		s := sp.style
		if s.size > 0 && s.size != size do android_set_span(env, str, relative_size_span_new(env, f32(s.size / size)), at, at + n)
		if tf := android_style_typeface(env, s, l.heading); tf != nil do android_set_span(env, str, typeface_span_new(env, tf), at, at + n)
		if s.color.a > 0 do android_set_span(env, str, foreground_color_span_new(env, android_argb(s.color)), at, at + n)
		at += n
	}
	return str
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
