#+build linux:android
#+private
package nv

// Android Scroll backend: an nv.NvScrollView (a ScrollView) around an nv.NvHolderView with the
// child, measured at the content's size (setFixedSize); the ScrollView scrolls it and clamps its
// offset on layout. It reports its offset (nativeScrolled) and, as the Scroll's hooks ask, the
// primary press for barrier and hdrag (nativePress: scroll_press) and a sideways wheel. With
// on_refresh it is an nv.NvRefreshScrollView, which also reports a drag down from the top (nativePull).

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	env := g_android.env
	flags := scroll_hook_flags(h)
	handle := jlong(uintptr(h))
	sv := h.scroll.on_refresh != nil ? nv_refresh_scroll_view_new(env, g_android.activity, handle, flags) : nv_scroll_view_new(env, g_android.activity, handle, flags)
	root := android_own_ref(env, sv)
	jni_delete_local_ref(env, sv)
	content := holder_view_new(env)
	view_group_add_view_simple(env, content, jobject(h.scroll.child))
	view_group_add_view_simple(env, root, content)
	h.native = rawptr(content)
	h.root = View(root)
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	_holder_remove(View(h.native), old, old_scope)
	_holder_add(View(h.native), h.scroll.child)
}

@(private)
_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	env := g_android.env
	if .Content in parts {
		_, _, w, ch := android_px_rect({0, 0, h.content.x, h.content.y})
		nv_holder_view_set_fixed_size(env, jobject(h.native), w, ch)
	}
	if .Offset in parts do nv_scroll_view_set_offset(env, jobject(h.root), android_dp(h.offset)) // after a pending layout
}

// An offset waiting for the pending layout counts: a View_List lays out against it.
@(private)
_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	return f64(nv_scroll_view_offset(g_android.env, jobject(h.root))) / android_density()
}

@(private)
_scroll_bar_width :: proc() -> f64 { return 0 } // overlaid

@(export, link_name="Java_nv_NvRefreshScrollView_nativePull")
jni_on_pull :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, kind: jint, dy: f32) {
	g_android.env = env
	context = g_main_ctx
	h := (^Scroll_State)(uintptr(handle))
	scroll_pull_notify(h, kind == 1 ? .Move : kind == 2 ? .Up : .Cancel, f64(dy) / android_density())
}

@(export, link_name="Java_nv_NvScrollView_nativeScrolled")
jni_on_scrolled :: proc "c" (env: JNI_Env, _: jclass, handle: jlong) {
	g_android.env = env
	context = g_main_ctx
	scroll_scrolled((^Scroll_State)(uintptr(handle)))
}

// kind: Pointer's order; `scrolled`: a child claimed the press or it went the system's slop down.
@(export, link_name="Java_nv_NvScrollView_nativePress")
jni_on_scroll_press :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, kind: jint, x, y: f32, scrolled: jboolean) -> jint {
	g_android.env = env
	context = g_main_ctx
	d := android_density()
	return jint(scroll_press((^Scroll_State)(uintptr(handle)), Pointer(clamp(kind, 0, 3)), f64(x) / d, f64(y) / d, scrolled = scrolled != 0))
}

// AXIS_HSCROLL's `h`, as a canvas's on_scroll dx.
@(export, link_name="Java_nv_NvScrollView_nativeHwheel")
jni_on_scroll_hwheel :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, x, y, h: f32) -> jboolean {
	g_android.env = env
	context = g_main_ctx
	d := android_density()
	return scroll_hwheel_notify((^Scroll_State)(uintptr(handle)), f64(x) / d, f64(y) / d, f64(h) * SCROLL_LINE) ? 1 : 0
}
