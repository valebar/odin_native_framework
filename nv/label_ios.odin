#+build darwin:ios
#+private
package nv

// iOS label backend: a UILabel in the system font (17pt, bold for a heading) changed by the style,
// with one line per "\n" (numberOfLines follows the text), or, with `wrap`, word-wrapped at its width.

import "core:strings"
import NS "core:sys/darwin/Foundation"

@(private)
_label_init :: proc(h: ^Label_State) {
	label := objc_own(ui_label_new())
	ui_label_set_font(label, (^UI_Font)(apple_font(h.label.style, 17, h.label.heading)))
	if h.label.style.color.a > 0 do send(nil, label, "setTextColor:", canvas_color(h.label.style.color))
	align := [Text_Align]NS.Integer{.Start = UI_TEXT_ALIGNMENT_NATURAL, .Center = UI_TEXT_ALIGNMENT_CENTER, .End = UI_TEXT_ALIGNMENT_RIGHT}
	send(nil, label, "setTextAlignment:", align[h.label.align])
	if h.label.wrap {
		send(nil, label, "setLineBreakMode:", UI_LINE_BREAK_BY_WORD_WRAPPING)
		send(nil, label, "setPreferredMaxLayoutWidth:", NS.Float(1e6)) // natural size: one line per "\n"
	}

	h.root = View(label)
	_label_update(h, ~{})
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts {
		if str := apple_spaced_text((^NS.Object)(h.root), h.label.text, h.label.style); str != nil {
			send(nil, (^UI_Label)(h.root), "setAttributedText:", str)
		} else {
			ui_label_set_text((^UI_Label)(h.root), ns_string(h.label.text))
		}
		if h.label.wrap {
			send(nil, (^UI_Label)(h.root), "setNumberOfLines:", NS.Integer(0))
		} else {
			ios_label_set_lines((^UI_Label)(h.root), h.label.text)
		}
	}
}

@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	size := send(NS.Size, (^UI_Label)(h.root), "sizeThatFits:", NS.Size{NS.Float(width), 1e6})
	return f64(size.height)
}

@(private)
ios_label_set_lines :: proc(label: ^UI_Label, text: string) {
	send(nil, label, "setNumberOfLines:", NS.Integer(strings.count(text, "\n") + 1))
}
