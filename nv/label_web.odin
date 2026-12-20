#+build js
#+private
package nv

// Web label backend: a div centering its text (a span, one line per "\n" cut with an ellipsis, or
// with `wrap` broken at the width) in the box a Row / Column stretches it to, as the other toolkits
// do, with the heading class for a heading and the style inline over it (letter-spacing and a
// unitless line-height too; CSS splits a line's leading evenly, Flutter in proportion).

import fmt "fmt"

@(private)
_label_init :: proc(h: ^Label_State) {
	l := h.label
	label := js_label(l.heading ? "nv-label nv-heading" : "nv-label", l.link)
	scope_on_dispose(web_release, rawptr(uintptr(label)))
	web_style_text(label, l.style)
	if l.style.letter_spacing != 0 do js_style(label, "letter-spacing", web_px(l.style.letter_spacing))
	if l.style.line_height > 0 do js_style(label, "line-height", fmt.tprint(l.style.line_height)) // unitless: × the font size
	if l.wrap do js_class(label, "nv-wrap", true)
	if l.wrap && l.max_lines > 0 {
		js_class(label, "nv-clamp", true)
		js_style(label, "--nv-lines", fmt.tprint(l.max_lines))
	}
	for sp in l.spans {
		run := web_create("span")
		web_style_text(run, sp.style)
		js_text(run, sp.text)
		js_label_run(label, run)
	}
	switch l.align {
	case .Start:
	case .Center: js_class(label, "nv-center", true)
	case .End:    js_class(label, "nv-end", true)
	}
	h.root = web_view(label)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do js_text(web_id(h.root), h.label.text)
}

@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	return js_measure_wrapped(web_id(h.root), width)
}
