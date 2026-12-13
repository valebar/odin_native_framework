#+build linux:android
#+private
package nv

// Android: the app's View (a global ref), nv's own ref to it released when the scope ends.

NATIVE_HOSTED :: true

_native_init :: proc(h: ^Native_State) {
	env := g_android.env
	v := jobject(h.native.view)
	// A view kept from a page or Scroll build that went is still in its old holder: addView would throw.
	if parent := view_get_parent(env, v); parent != nil {
		view_group_remove_view(env, parent, v)
		jni_delete_local_ref(env, parent)
	}
	h.root = View(android_own_ref(env, v))
}
