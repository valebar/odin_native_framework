#+build linux:android
#+private
package nv

// Android View_List holders: a holder ViewGroup (it clips its children), as a Flex holds its
// children; a row taken out leaves at once, its global refs go with its scope.

_holder_create :: proc() -> View {
	return View(holder_view_new(g_android.env))
}

_holder_add :: proc(holder, child: View) {
	view_group_add_view_simple(g_android.env, jobject(holder), jobject(child))
}

_holder_remove :: proc(holder, child: View, scope: ^Scope) {
	env := g_android.env
	nv_input_listener_blur(env, jobject(child)) // a field's keyboard goes with it
	view_group_remove_view(env, jobject(holder), jobject(child))
	scope_retire(scope)
}
