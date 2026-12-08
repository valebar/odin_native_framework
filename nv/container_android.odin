#+build linux:android
#+private
package nv

// Android container backend: an nv.NvHolderView, the border box, with the rounded, stroked
// GradientDrawable as its background and its outline clipping the child, which the core places
// inside the border and padding.

@(private)
_container_init :: proc(h: ^Container_State) {
	env := g_android.env
	c := &h.container
	root := holder_view_new(env)
	bg := gradient_drawable_new(env)
	gradient_drawable_set_color(env, bg, android_argb(c.color))
	gradient_drawable_set_corner_radius(env, bg, f32(android_dp(c.radius)))
	if c.border_width > 0 do gradient_drawable_set_stroke(env, bg, android_dp(c.border_width), android_argb(c.border_color))
	view_set_background(env, root, bg)
	view_set_clip_to_outline(env, root, true) // the background's rounded outline
	h.box = rawptr(android_own_ref(env, bg))
	jni_delete_local_ref(env, bg)
	if c.child != nil do view_group_add_view_simple(env, root, jobject(c.child))
	h.root = View(root)
}

// The size is the core's.
@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if .Color in parts do gradient_drawable_set_color(g_android.env, jobject(h.box), android_argb(h.container.color)) // the drawable invalidates itself
}
