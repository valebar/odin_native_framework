#+build darwin:ios
#+private
package nv

// iOS label backend: a UILabel in the system font (17pt, bold for a heading) changed by the style,
// with one line per "\n" (numberOfLines follows the text).

import "core:strings"
import NS "core:sys/darwin/Foundation"

@(private)
_label_init :: proc(h: ^Label_State) {
	label := objc_own(ui_label_new())
	ui_label_set_font(label, (^UI_Font)(apple_font(h.label.style, 17, h.label.heading)))
	if h.label.style.color.a > 0 do send(nil, label, "setTextColor:", canvas_color(h.label.style.color))

	h.root = View(label)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts {
		ui_label_set_text((^UI_Label)(h.root), ns_string(h.label.text))
		ios_label_set_lines((^UI_Label)(h.root), h.label.text)
	}
}

@(private)
ios_label_set_lines :: proc(label: ^UI_Label, text: string) {
	send(nil, label, "setNumberOfLines:", NS.Integer(strings.count(text, "\n") + 1))
}
