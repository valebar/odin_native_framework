#+build js
#+private
package nv

// Web label backend: a div centering one line of text (a span, cut with an ellipsis) in the box a
// Row / Column stretches it to, as the other toolkits do, with the heading class for a heading and
// the style inline over it.

@(private)
_label_init :: proc(h: ^Label_State) {
	label := js_label(h.label.heading ? "nv-label nv-heading" : "nv-label")
	scope_on_dispose(web_release, rawptr(uintptr(label)))
	web_style_text(label, h.label.style)
	h.root = web_view(label)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do js_text(web_id(h.root), h.label.text)
}
