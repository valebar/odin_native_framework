#+build linux:android
#+private
package nv

// Android Layout backend: an nv.NvHolderView holding the child; the core's layout calls on_layout.

@(private)
_layout_init :: proc(h: ^Layout_State) {
	env := g_android.env
	root := holder_view_new(env)
	view_group_add_view_simple(env, root, jobject(h.layout.child))
	h.root = View(root)
}
