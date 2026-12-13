#+build linux:android
#+private
package nv

// Android Scroll backend: a ScrollView around an nv.NvHolderView with the child, measured at the
// content's size (setFixedSize); the ScrollView scrolls it and clamps its offset on layout. With
// on_refresh it is an nv.NvRefreshScrollView, which reports a drag down from the top (nativePull).

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	env := g_android.env
	sv := h.scroll.on_refresh != nil ? nv_refresh_scroll_view_new(env, g_android.activity, jlong(uintptr(h))) : scroll_view_new(env, g_android.activity)
	root := android_own_ref(env, sv)
	jni_delete_local_ref(env, sv)
	content := holder_view_new(env)
	view_group_add_view_simple(env, content, jobject(h.scroll.child))
	view_group_add_view_simple(env, root, content)
	h.native = rawptr(content)
	h.root = View(root)
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	env := g_android.env
	nv_input_listener_blur(env, jobject(old)) // a field's keyboard goes with it
	view_group_remove_view(env, jobject(h.native), jobject(old))
	view_group_add_view_simple(env, jobject(h.native), jobject(h.scroll.child))
	scope_retire(old_scope) // old's global refs
}

@(private)
_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	env := g_android.env
	if .Content in parts {
		_, _, w, ch := android_px_rect({0, 0, h.content.x, h.content.y})
		nv_holder_view_set_fixed_size(env, jobject(h.native), w, ch)
	}
	if .Offset in parts do nv_holder_view_scroll_to(env, jobject(h.root), android_dp(h.offset)) // after a pending layout
}

@(private)
_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	return f64(view_get_scroll_y(g_android.env, jobject(h.root))) / android_density()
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
