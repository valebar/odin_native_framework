#+build darwin:default
#+private
package nv

// macOS label backend: an NSTextField label in the system font (bold 17pt for a heading, 15pt
// otherwise) changed by the style; with spans an attributed string. With wrap and max_lines its
// cell stops at that many lines and cuts the last with an ellipsis (measured that way too).

import "core:math"
import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

@(private)
_label_init :: proc(h: ^Label_State) {
	label := text_field_label(ns_string("")) // autoreleased; *_create returns owned views
	text_field_set_font(label, (^NS_Font)(apple_font(h.label.style, label_system_size(h), h.label.heading)))
	if h.label.style.color.a > 0 do text_field_set_text_color(label, (^AK.Color)(canvas_color(h.label.style.color)))
	// NSTextAlignment: natural 4; center / right are 1 / 2 on arm64 (iOS's values), 2 / 1 on x86_64.
	align := [Text_Align]NS.Integer{.Start = 4, .Center = ODIN_ARCH == .arm64 ? 1 : 2, .End = ODIN_ARCH == .arm64 ? 2 : 1}
	send(nil, label, "setAlignment:", align[h.label.align])
	if h.label.wrap {
		cell := send(^NS.Object, label, "cell")
		send(nil, cell, "setWraps:", NS.BOOL(true))
		send(nil, label, "setLineBreakMode:", NS.Integer(0)) // NSLineBreakByWordWrapping
		send(nil, label, "setMaximumNumberOfLines:", NS.Integer(max(h.label.max_lines, 0)))
		if h.label.max_lines > 0 do send(nil, cell, "setTruncatesLastVisibleLine:", NS.BOOL(true))
		send(nil, label, "setPreferredMaxLayoutWidth:", NS.Float(1e6)) // natural size: one line per "\n"
	}
	objc_own(label)->retain()

	h.root = View(label)
	_label_update(h, {.Text}) // after the alignment and line breaks: an attributed string takes them
}

// The system font's size: a heading's, else a label's.
@(private = "file")
label_system_size :: proc "contextless" (h: ^Label_State) -> f64 {
	return h.label.heading ? 17 : 15
}

// Spans, or a style with letter spacing or a line height, set the text as an attributed string.
@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text not_in parts do return
	if str := apple_label_text((^NS.Object)(h.root), h, label_system_size(h)); str != nil {
		send(nil, (^NS.Object)(h.root), "setAttributedStringValue:", str)
		return
	}
	text_field_set_string((^Text_Field)(h.root), ns_string(h.label.text))
}

@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	cell := send(^NS.Object, (^NS.Object)(h.root), "cell")
	size := send(NS.Size, cell, "cellSizeForBounds:", NS.Rect{size = {NS.Float(width), 1e6}})
	return math.ceil(f64(size.height)) // a frame exactly 3 × 19.2 high can lose its last line (truncatesLastVisibleLine)
}
