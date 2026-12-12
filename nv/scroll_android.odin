#+build linux:android
#+private
package nv

// Android Scroll backend: a ScrollView around an nv.NvHolderView with the child, measured at the
// content's size (setFixedSize); the ScrollView scrolls it and clamps its offset on layout.

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	env := g_android.env
	sv := scroll_view_new(env, g_android.activity)
	root := android_own_ref(env, sv)
	jni_delete_local_ref(env, sv)
	content := holder_view_new(env)
	view_group_add_view_simple(env, content, jobject(h.scroll.child))
	view_group_add_view_simple(env, root, content)
	h.native = rawptr(content)
	h.root = View(root)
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
