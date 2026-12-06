#+build linux:android
#+private
package nv

// Android tooltips: no hover, so a canvas area's tooltip is the long press's bubble (tooltip.odin):
// a TextView on a rounded GradientDrawable, added to the window's decor view over everything (not
// clickable: touches go through). A view's own tooltip is View.setTooltipText, whose long press
// and hover the platform runs; the bar's icon actions already show their titles that way.

g_tip_bubble: jobject // global ref; nil when none shows

_canvas_tooltip :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {}

_tip_bubble_show :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {
	_tip_bubble_hide()
	env := g_android.env
	activity := g_android.activity
	window := activity_get_window(env, activity)
	decor := window_get_decor_view(env, window)
	jni_delete_local_ref(env, window)
	defer jni_delete_local_ref(env, decor)
	d := android_density()
	win := [2]f64{f64(view_get_width(env, decor)) / d, f64(view_get_height(env, decor)) / d}
	loc: [2]jint
	arr := jni_int_array(env, 2)
	view_get_location_in_window(env, jobject(h.view), arr)
	jni_get_ints(env, arr, loc[:])
	jni_delete_local_ref(env, arr)
	centre := [2]f64{f64(loc[0]) / d + rect[0] + rect[2] / 2, f64(loc[1]) / d + rect[1] + rect[3] / 2}

	fill, ink := tip_bubble_colors()
	tv := text_view_new(env, activity)
	defer jni_delete_local_ref(env, tv)
	text_view_set_text(env, tv, text)
	text_view_set_text_size(env, tv, TIP_FONT_SIZE)
	text_view_set_text_color(env, tv, android_argb(ink))
	text_view_set_gravity(env, tv, 16) // CENTER_VERTICAL
	bg := gradient_drawable_new(env)
	gradient_drawable_set_color(env, bg, android_argb(fill))
	gradient_drawable_set_corner_radius(env, bg, f32(android_dp(TIP_RADIUS)))
	view_set_background(env, tv, bg)
	jni_delete_local_ref(env, bg)
	view_set_padding(env, tv, android_dp(TIP_PAD_H), android_dp(TIP_PAD_V), android_dp(TIP_PAD_H), android_dp(TIP_PAD_V))
	view_set_minimum_height(env, tv, android_dp(TIP_MIN_HEIGHT))
	at_most := int(i32(-0x80000000)) | android_dp(tip_text_max_width(win.x) + 2 * TIP_PAD_H) // MeasureSpec.AT_MOST
	view_measure(env, tv, at_most, 0)
	w, ht := int(view_get_measured_width(env, tv)), int(view_get_measured_height(env, tv))
	box := tip_bubble_box(centre, {f64(w) / d, f64(ht) / d}, win)

	lp := frame_lp_new_gravity(env, w, ht, 0x33) // Gravity.TOP | LEFT
	view_group_margin_layout_params_set_margins(env, lp, android_dp(box[0]), android_dp(box[1]), 0, 0)
	view_group_add_view(env, decor, tv, lp)
	jni_delete_local_ref(env, lp)
	g_tip_bubble = jni_new_global_ref(env, tv)
}

_tip_bubble_hide :: proc() {
	if g_tip_bubble == nil do return
	env := g_android.env
	if parent := view_get_parent(env, g_tip_bubble); parent != nil {
		view_group_remove_view(env, parent, g_tip_bubble)
		jni_delete_local_ref(env, parent)
	}
	jni_delete_global_ref(env, g_tip_bubble)
	g_tip_bubble = nil
}

_view_set_tooltip :: proc(v: View, text: string) {
	view_set_tooltip_text(g_android.env, jobject(v), text)
}
