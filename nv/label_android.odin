#+build linux:android
#+private
package nv

// Android label backend: a TextView, 20sp bold as a heading, 16sp otherwise, changed by the style
// (android_style_text, theme_android.odin). It doesn't wrap (horizontal scrolling): a line per
// "\n", as elsewhere, since the core sizes it by its unwrapped lines.

@(private)
_label_init :: proc(h: ^Label_State) {
	env := g_android.env

	tv := text_view_new(env, g_android.activity)
	android_style_text(env, tv, h.label.style, h.label.heading ? 20 : 16, h.label.heading) // sp
	text_view_set_horizontally_scrolling(env, tv, true)

	h.root = View(android_own_ref(env, tv))
	jni_delete_local_ref(env, tv)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do text_view_set_text(g_android.env, jobject(h.root), h.label.text)
}
