#+build linux:android
#+private
package nv

// Android stock controls (controls.odin): a Switch (its text the label, so a stretched one is a
// settings row), a CheckBox or a RadioButton (outside a RadioGroup: it stands alone), a drop-down nv.NvSpinner over an nv.NvSelectAdapter, a SeekBar in whole
// steps, a row of clickable TextViews for Segmented (Material's outlined toggle group), and a
// PopupMenu (nv.NvMenu). nv.NvControls forwards the events. Programmatic changes fire the
// listeners too; the core's silent flags and same-value checks drop them.

@(private = "file") SHOW_DIVIDER_MIDDLE :: 2
@(private = "file") SLIDER_CONTINUOUS_STEPS :: 1000

@(private = "file")
controls_listener :: proc(env: JNI_Env, h: rawptr, index := 0) -> jobject {
	l := nv_controls_new(env, i64(uintptr(h)), index)
	ref := android_own_ref(env, l)
	jni_delete_local_ref(env, l)
	return ref
}

@(private = "file")
controls_tint :: proc(env: JNI_Env, v: jobject) {
	if g_theme.accent.a > 0 do nv_controls_tint(env, v, android_argb(g_theme.accent))
}

// ---- Toggle ----

_toggle_init :: proc(h: ^Toggle_State) {
	env := g_android.env
	b: jobject
	switch h.toggle.kind {
	case .Switch:   b = switch_new(env, g_android.activity)
	case .Checkbox: b = check_box_new(env, g_android.activity)
	case .Radio:    b = radio_button_new(env, g_android.activity)
	}
	if h.toggle.label != "" do text_view_set_text(env, b, h.toggle.label)
	android_style_text(env, b, h.toggle.style, 16)
	controls_tint(env, b)
	compound_button_set_checked(env, b, h.toggle.on) // before the listener
	l := controls_listener(env, h)
	compound_button_set_on_checked_change_listener(env, b, l)
	h.root = View(android_own_ref(env, b))
	h.control, h.target = rawptr(h.root), rawptr(l)
	jni_delete_local_ref(env, b)
	_toggle_update(h, {.Enabled})
}

_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	env := g_android.env
	v := jobject(h.control)
	if .On in parts do compound_button_set_checked(env, v, h.toggle.on) // its listener finds the core's state
	if .Enabled in parts do view_set_enabled(env, v, !h.disabled)
}

@(export, link_name="Java_nv_NvControls_nativeOnToggle")
jni_toggle_on_change :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, on: jboolean) {
	h := (^Toggle_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	callback_enter()
	defer callback_exit()
	toggle_notify(h, on != 0)
}

// ---- Select ----

_select_init :: proc(h: ^Select_State) {
	env := g_android.env
	sp := nv_spinner_new(env, g_android.activity, i64(uintptr(h)))
	adapter := nv_select_adapter_new(env, g_android.activity)
	s := h.select.style
	nv_select_adapter_style(env, adapter, f32(s.size > 0 ? s.size : 16), s.color.a > 0 ? android_argb(s.color) : 0, android_style_typeface(env, s, false))
	abs_spinner_set_adapter(env, sp, adapter)
	android_tint_accent(env, sp) // the arrow
	l := controls_listener(env, h)
	adapter_view_set_on_item_selected_listener(env, sp, l)
	h.root = View(android_own_ref(env, sp))
	// The Spinner posts its selection: it may come after the scope died.
	scope_on_dispose(proc(data: rawptr) { adapter_view_set_on_item_selected_listener(g_android.env, jobject(data), nil) }, rawptr(h.root))
	h.control = rawptr(h.root)
	h.target = rawptr(android_own_ref(env, adapter))
	jni_delete_local_ref(env, adapter)
	jni_delete_local_ref(env, sp)
	_select_update(h, ~{})
}

_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	env := g_android.env
	sp := jobject(h.control)
	if .Options in parts {
		adapter := jobject(h.target)
		array_adapter_clear(env, adapter)
		for o in h.select.options do nv_select_adapter_option(env, adapter, o)
	}
	// A Spinner always shows one: -1 shows the first, as it does without options.
	if (.Selected in parts || .Options in parts) && len(h.select.options) > 0 do abs_spinner_set_selection(env, sp, max(h.select.selected, 0))
	if .Enabled in parts do view_set_enabled(env, sp, !h.disabled)
}

// Also for setSelection and the first layout, after the core set h.select.selected: those are
// the index the Spinner shows, which select_notify drops (and the shown first while it is -1).
@(export, link_name="Java_nv_NvControls_nativeOnSelect")
jni_select_on_change :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, index: jint) {
	h := (^Select_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	if h.select.selected < 0 && index == 0 do return
	callback_enter()
	defer callback_exit()
	select_notify(h, int(index))
}

// A pick in the Spinner's popup, the current item's too (nv.NvSpinner.setSelection).
@(export, link_name="Java_nv_NvSpinner_nativeOnPick")
jni_select_on_pick :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, index: jint) {
	h := (^Select_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	callback_enter()
	defer callback_exit()
	select_pick_notify(h, int(index))
}

// ---- Slider ----

// The SeekBar's 0 ..= n: a step each, or 1000 continuous.
@(private = "file")
slider_steps :: proc "contextless" (s: ^Slider) -> int {
	if s.step <= 0 do return SLIDER_CONTINUOUS_STEPS
	return max(1, int((s.max - s.min) / s.step + 0.5))
}

_slider_init :: proc(h: ^Slider_State) {
	env := g_android.env
	sb := seek_bar_new(env, g_android.activity)
	progress_bar_set_min_width(env, sb, android_dp(160)) // as wide as elsewhere outside a Column
	progress_bar_set_max(env, sb, slider_steps(&h.slider))
	controls_tint(env, sb)
	l := controls_listener(env, h)
	seek_bar_set_on_seek_bar_change_listener(env, sb, l)
	h.root = View(android_own_ref(env, sb))
	h.control, h.target = rawptr(h.root), rawptr(l)
	jni_delete_local_ref(env, sb)
	_slider_update(h, ~{})
}

_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	env := g_android.env
	sb := jobject(h.control)
	if .Value in parts {
		s := &h.slider
		progress_bar_set_progress(env, sb, int((s.value - s.min) / (s.max - s.min) * f64(slider_steps(s)) + 0.5))
	}
	if .Enabled in parts do view_set_enabled(env, sb, !h.disabled)
}

@(export, link_name="Java_nv_NvControls_nativeOnSlide")
jni_slider_on_change :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, progress: jint, end: jboolean) {
	h := (^Slider_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	s := &h.slider
	callback_enter()
	defer callback_exit()
	slider_notify(h, s.min + (s.max - s.min) * f64(progress) / f64(slider_steps(s)), end != 0)
}

// ---- Segmented ----

_segmented_init :: proc(h: ^Segmented_State) {
	env := g_android.env
	activity := g_android.activity
	p := theme_palette()
	row := linear_layout_new(env, activity)
	linear_layout_set_orientation(env, row, int(Axis.Horizontal))
	linear_layout_set_measure_with_largest_child_enabled(env, row, true) // equal segments
	radius := f32(android_dp(4))
	frame := gradient_drawable_new(env)
	gradient_drawable_set_corner_radius(env, frame, radius)
	gradient_drawable_set_stroke(env, frame, android_dp(1), android_argb(p.separator))
	view_set_background(env, row, frame)
	view_set_clip_to_outline(env, row, true) // the selected fill inside the rounded corners
	divider := gradient_drawable_new(env)
	gradient_drawable_set_color(env, divider, android_argb(p.separator))
	gradient_drawable_set_size(env, divider, android_dp(1), 1)
	linear_layout_set_divider_drawable(env, row, divider)
	linear_layout_set_show_dividers(env, row, SHOW_DIVIDER_MIDDLE)
	view_set_padding(env, row, android_dp(1), android_dp(1), android_dp(1), android_dp(1)) // inside the stroke
	for o, i in h.segmented.options {
		cell := text_view_new(env, activity)
		text_view_set_text(env, cell, o)
		text_view_set_text_size(env, cell, 14)
		text_view_set_single_line(env, cell)
		text_view_set_gravity(env, cell, ANDROID_GRAVITY_CENTER)
		view_set_minimum_height(env, cell, android_dp(36))
		view_set_padding(env, cell, android_dp(16), 0, android_dp(16), 0)
		view_set_on_click_listener(env, cell, controls_listener(env, h, i)) // makes it clickable
		lp := linear_lp_new(env, 0, LAYOUT_WRAP_CONTENT, 1)
		view_group_add_view(env, row, cell, lp)
		jni_delete_local_ref(env, lp)
		append(&h.cells, rawptr(android_own_ref(env, cell)))
		jni_delete_local_ref(env, cell)
	}
	h.root = View(android_own_ref(env, row))
	h.control = rawptr(h.root)
	jni_delete_local_ref(env, divider)
	jni_delete_local_ref(env, frame)
	jni_delete_local_ref(env, row)
	_segmented_update(h, ~{})
}

_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	env := g_android.env
	if .Selected in parts do segmented_paint(h)
	if .Enabled in parts {
		for c in h.cells do view_set_enabled(env, jobject(c), !h.disabled)
		view_set_alpha(env, jobject(h.control), h.disabled ? 0.38 : 1)
	}
}

// The selected segment in the accent on a faint accent fill, the others in the secondary text
// color; each with a ripple.
@(private = "file")
segmented_paint :: proc(h: ^Segmented_State) {
	env := g_android.env
	p := theme_palette()
	a := p.accent
	ripple_color := color_state_list_value_of(env, android_argb({a.r, a.g, a.b, 0.16}))
	defer jni_delete_local_ref(env, ripple_color)
	for c, i in h.cells {
		on := i == h.segmented.selected
		fill := gradient_drawable_new(env)
		gradient_drawable_set_color(env, fill, on ? android_argb({a.r, a.g, a.b, 0.12}) : 0)
		mask := gradient_drawable_new(env)
		gradient_drawable_set_color(env, mask, -1)
		bg := ripple_drawable_new(env, ripple_color, fill, mask)
		view_set_background(env, jobject(c), bg)
		text_view_set_text_color(env, jobject(c), android_argb(on ? a : p.secondary_text))
		jni_delete_local_ref(env, bg)
		jni_delete_local_ref(env, mask)
		jni_delete_local_ref(env, fill)
	}
}

@(export, link_name="Java_nv_NvControls_nativeOnSegment")
jni_segmented_on_change :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, index: jint) {
	h := (^Segmented_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	callback_enter()
	defer callback_exit()
	segmented_notify(h, int(index))
	segmented_paint(h) // the pick, or the app's set; h lives until callback_exit
}

// ---- Menu ----

// h.native is the nv.NvMenu's global ref, deleted by whichever of the answer and _menu_close
// comes first; after a close the Java side answers nothing.
_menu_show :: proc(h: ^Menu_State) {
	env := g_android.env
	m := nv_menu_new(env, g_android.activity, i64(uintptr(h)))
	for it in h.menu.items do nv_menu_add(env, m, it.title, it.destructive, it.disabled, it.checked)
	x0, y0, x1, y1 := android_px_rect(h.rect)
	nv_menu_show(env, m, jobject(h.anchor), x0, y0, x1 - x0, y1 - y0) // shown once posted
	h.native = rawptr(jni_new_global_ref(env, m))
	jni_delete_local_ref(env, m)
}

_menu_close :: proc(h: ^Menu_State) {
	if h.native == nil do return
	env := g_android.env
	nv_menu_close(env, jobject(h.native))
	jni_delete_global_ref(env, jobject(h.native))
	h.native = nil
}

@(export, link_name="Java_nv_NvMenu_nativeOnMenu")
jni_menu_on_answer :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, index: jint) {
	h := (^Menu_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	if h.native != nil {
		jni_delete_global_ref(env, jobject(h.native))
		h.native = nil
	}
	callback_enter()
	defer callback_exit()
	menu_notify(h, int(index))
}
