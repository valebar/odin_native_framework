#+build linux:android
#+private
package nv

// Android Row / Column backend: an nv.NvHolderView holding the children, which the core places.

@(private)
_flex_create :: proc(f: Flex) -> View {
	env := g_android.env
	root := holder_view_new(env)
	for c in f.children do view_group_add_view_simple(env, root, jobject(c.view))
	return View(root)
}
