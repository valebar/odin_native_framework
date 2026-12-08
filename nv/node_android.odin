#+build linux:android
#+private
package nv

// The core's layout on Android: a view's frame (px, edges rounded from dp) goes into its
// LayoutParams in its parent nv.NvHolderView (Row / Column, Container, the overlays, Layout, the
// page's nv.NvPageView), which measures and lays the child out there. A dialog body and a bar view
// are placed by their holders (dialog_android.odin, nav_android.odin).

import "core:math"

@(private) LAYOUT_MATCH_PARENT :: -1
@(private) LAYOUT_WRAP_CONTENT :: -2

_view_place :: proc(v: View, r: Rect) {
	if dialog_body_place(v, r) || nav_bar_view_place(v, r) do return
	x0, y0, x1, y1 := android_px_rect(r)
	nv_holder_view_place(g_android.env, jobject(v), x0, y0, x1 - x0, y1 - y0)
}

// Measured at most the screen's size, as a WRAP_CONTENT child of the screen is, so a text longer
// than the screen wraps as it did in the native layout.
_view_measure :: proc(v: View) -> [2]f64 {
	env := g_android.env
	if g_android.screen == {} do android_screen_read(env)
	AT_MOST :: 2 << 30
	view_measure(env, jobject(v), int(i32(u32(AT_MOST | g_android.screen.x))), int(i32(u32(AT_MOST | g_android.screen.y))))
	d := android_density()
	return {f64(view_get_measured_width(env, jobject(v))) / d, f64(view_get_measured_height(env, jobject(v))) / d}
}

// The screen's size (rotation changes it).
android_screen_read :: proc(env: JNI_Env) {
	res := context_get_resources(env, g_android.activity)
	metrics := resources_get_display_metrics(env, res)
	g_android.screen = {int(display_metrics_width_pixels(env, metrics)), int(display_metrics_height_pixels(env, metrics))}
	jni_delete_local_ref(env, metrics)
	jni_delete_local_ref(env, res)
}

// A dp rect's edges in px. A half pixel rounds up on both edges whatever the float noise, so a
// measured size stays (pixel_rect's rule on Apple).
android_px_rect :: proc(r: Rect) -> (x0, y0, x1, y1: int) {
	d := android_density()
	snap :: proc(v, d: f64) -> int { return int(math.floor(v * d + 0.5 + 1e-6)) }
	return snap(r.x, d), snap(r.y, d), snap(r.x + r.w, d), snap(r.y + r.h, d)
}

// An owned (scope) nv.NvHolderView, a global ref.
holder_view_new :: proc(env: JNI_Env) -> jobject {
	v := nv_holder_view_new(env, g_android.activity)
	ref := android_own_ref(env, v)
	jni_delete_local_ref(env, v)
	return ref
}
