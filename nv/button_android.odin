#+build linux:android
#+private
package nv

import "core:strings"

// Android button backend: an android.widget.Button. nv.NvClickListener (Java shim) forwards
// its OnClickListener callback. Default keeps the theme's background (tinted with the theme's
// accent); Filled, Text and Outlined replace it with a GradientDrawable under a ripple, inset
// like the theme's; Icon with a borderless oval ripple, no padding or minimum size. The icon is a
// Material path drawable in the text's color.

@(private = "file") BUTTON_RADIUS :: 4 // dp
@(private = "file") BUTTON_INSET :: 6 // dp, the theme's button background's insets
@(private = "file") BUTTON_INSET_SIDE :: 4

@(private)
_button_init :: proc(h: ^Button_State) {
	env := g_android.env

	b := button_new(env, g_android.activity)
	if h.button.kind == .Default do android_tint_accent(env, b)
	if h.button.kind == .Icon {
		text_view_set_min_width(env, b, 0)
		text_view_set_min_height(env, b, 0)
		view_set_minimum_width(env, b, 0)
		view_set_minimum_height(env, b, 0)
		text_view_set_all_caps(env, b, false)
	}
	s := button_colors(env, b, h.button)
	android_style_text(env, b, s)
	button_text_color(env, b, h.button.kind, s, true)

	listener := nv_click_listener_new(env, i64(uintptr(h)))
	view_set_on_click_listener(env, b, listener)

	h.root = View(android_own_ref(env, b))
	h.control = rawptr(h.root)
	h.target = rawptr(android_own_ref(env, listener))
	jni_delete_local_ref(env, listener)
	jni_delete_local_ref(env, b)
	_button_update(h, ~{.Color}) // the colours are set above
}

// The text colour: the style's, else an Icon's the theme's text; a Default keeps the theme's own
// list (its disabled grey), taken from a new button when a set colour is cleared.
@(private = "file")
button_text_color :: proc(env: JNI_Env, b: jobject, kind: Button_Kind, s: Text_Style, fresh: bool) {
	if s.color.a > 0 {
		text_view_set_text_color(env, b, android_argb(s.color))
	} else if kind != .Default {
		text_view_set_text_color(env, b, android_argb(theme_palette().text))
	} else if !fresh {
		src := button_new(env, g_android.activity)
		list := text_view_get_text_colors(env, src)
		text_view_set_text_color_list(env, b, list)
		jni_delete_local_ref(env, list)
		jni_delete_local_ref(env, src)
	}
}

// The kind's background for its colour, and the style with the text colour that goes with it.
@(private = "file")
button_colors :: proc(env: JNI_Env, b: jobject, bt: Button) -> Text_Style {
	s := bt.style
	switch bt.kind {
	case .Default:
		if s.color.a == 0 && bt.color.a > 0 do s.color = bt.color
		if g_theme.accent.a > 0 && s.color.a == 0 do s.color = {1, 1, 1, 1} // on the accent
	case .Icon: // its colour, else the style's, else the theme's text colour
		if bt.color.a > 0 do s.color = bt.color
		ink := s.color.a > 0 ? s.color : theme_palette().text
		button_icon_background(env, b, ink)
	case .Filled, .Text, .Outlined:
		color := bt.color.a > 0 ? bt.color : theme_palette().accent
		if s.color.a == 0 do s.color = bt.kind == .Filled ? {1, 1, 1, 1} : color
		button_background(env, b, bt.kind, color)
	}
	return s
}

// Material's IconButton ink: a ripple in an oval over the view (an unbounded one would fill the
// nearest ancestor with a background), nothing at rest, no padding.
@(private = "file")
button_icon_background :: proc(env: JNI_Env, b: jobject, ink: Color) {
	list := color_state_list_value_of(env, android_argb({ink.r, ink.g, ink.b, 0.16}))
	defer jni_delete_local_ref(env, list)
	mask := gradient_drawable_new(env)
	defer jni_delete_local_ref(env, mask)
	gradient_drawable_set_shape(env, mask, 1) // OVAL
	gradient_drawable_set_color(env, mask, -1)
	ripple := ripple_drawable_new(env, list, nil, mask)
	defer jni_delete_local_ref(env, ripple)
	view_set_background(env, b, ripple)
	view_set_state_list_animator(env, b, nil)
	view_set_padding(env, b, 0, 0, 0, 0)
	tag := jni_string(env, NV_STYLED_TAG)
	view_set_tag(env, b, tag)
	jni_delete_local_ref(env, tag)
}

// A fill (Filled) or a frame (Outlined) or nothing (Text) in `color`, with a ripple, flat.
@(private = "file")
button_background :: proc(env: JNI_Env, b: jobject, kind: Button_Kind, color: Color) {
	radius := f32(android_dp(BUTTON_RADIUS))
	shape := gradient_drawable_new(env)
	defer jni_delete_local_ref(env, shape)
	gradient_drawable_set_corner_radius(env, shape, radius)
	gradient_drawable_set_color(env, shape, kind == .Filled ? android_argb(color) : 0)
	if kind == .Outlined do gradient_drawable_set_stroke(env, shape, android_dp(1), android_argb(color))
	mask := gradient_drawable_new(env) // the ripple's bounds: the shape's even where it is clear
	defer jni_delete_local_ref(env, mask)
	gradient_drawable_set_corner_radius(env, mask, radius)
	gradient_drawable_set_color(env, mask, -1)
	ripple_color := kind == .Filled ? Color{1, 1, 1, 0.24} : Color{color.r, color.g, color.b, 0.16}
	list := color_state_list_value_of(env, android_argb(ripple_color))
	defer jni_delete_local_ref(env, list)
	ripple := ripple_drawable_new(env, list, shape, mask)
	defer jni_delete_local_ref(env, ripple)
	side, inset := android_dp(BUTTON_INSET_SIDE), android_dp(BUTTON_INSET)
	bg := inset_drawable_new(env, ripple, side, inset, side, inset)
	defer jni_delete_local_ref(env, bg)
	view_set_background(env, b, bg)
	view_set_state_list_animator(env, b, nil) // no press elevation: Material's flat buttons
	view_set_padding(env, b, side + android_dp(16), inset, side + android_dp(16), inset) // the inset's padding replaced
	tag := jni_string(env, NV_STYLED_TAG) // NvDialog.lighten leaves its colours alone
	view_set_tag(env, b, tag)
	jni_delete_local_ref(env, tag)
}

@(private = "file") NV_STYLED_TAG :: "nv.styled" // NvDialog.STYLED

// The title, after the icon as an ImageSpan at 18 dp in the current text color, so the two stay
// together in a wide button (a compound drawable would sit at the edge).
@(private = "file")
button_set_title :: proc(env: JNI_Env, h: ^Button_State) {
	v := jobject(h.control)
	icon := h.button.icon
	if icon == .None {
		text_view_set_text(env, v, h.button.title)
		return
	}
	c := u32(text_view_get_current_text_color(env, v))
	color := Color{f32(c >> 16 & 0xff) / 255, f32(c >> 8 & 0xff) / 255, f32(c & 0xff) / 255, f32(c >> 24) / 255}
	str := spannable_string_new(env, strings.concatenate({"\uFFFC", h.button.title}, context.temp_allocator))
	defer jni_delete_local_ref(env, str)
	if d := android_path_drawable(env, material_icon_paths[icon], color); d != nil {
		defer jni_delete_local_ref(env, d)
		size, gap := android_dp(18), android_dp(8)
		if h.button.kind == .Icon do size, gap = android_dp(h.button.style.size > 0 ? h.button.style.size : 24), 0 // Material's icon alone
		spaced := inset_drawable_new(env, d, 0, 0, gap, 0)
		defer jni_delete_local_ref(env, spaced)
		drawable_set_bounds(env, spaced, 0, 0, size + gap, size)
		ALIGN_CENTER :: 2
		SPAN_EXCLUSIVE_EXCLUSIVE :: 33
		span := image_span_new(env, spaced, ALIGN_CENTER)
		defer jni_delete_local_ref(env, span)
		spannable_set_span(env, str, span, 0, 1, SPAN_EXCLUSIVE_EXCLUSIVE)
	}
	jni_call_void(env, v, &jm_text_view_set_text, jv_obj(str))
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	env := g_android.env
	v := jobject(h.control)
	if .Enabled in parts {
		view_set_enabled(env, v, !h.disabled)
		// The theme greys only its own untinted button: a set fill or text color stays, so fade it.
		themed := h.button.kind == .Default && g_theme.accent.a == 0 && h.button.color.a == 0 && h.button.style.color.a == 0
		if !themed do view_set_alpha(env, v, h.disabled ? 0.38 : 1)
	}
	if .Color in parts {
		button_text_color(env, v, h.button.kind, button_colors(env, v, h.button), false)
	}
	// The icon takes the text's color for the new state.
	if .Title in parts || (.Enabled in parts || .Color in parts) && h.button.icon != .None do button_set_title(env, h)
}

@(export, link_name="Java_nv_NvClickListener_nativeOnClick")
jni_button_on_click :: proc "c" (env: JNI_Env, _: jclass, handle: jlong) {
	h := (^Button_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	button_notify(h)
}
