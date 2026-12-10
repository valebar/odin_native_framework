#+build darwin:default
#+private
package nv

// macOS label backend: an NSTextField label in the system font (bold 17pt for a heading, 15pt
// otherwise) changed by the style.

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

@(private)
_label_init :: proc(h: ^Label_State) {
	label := text_field_label(ns_string(h.label.text)) // autoreleased; *_create returns owned views
	text_field_set_font(label, (^NS_Font)(apple_font(h.label.style, h.label.heading ? 17 : 15, h.label.heading)))
	if h.label.style.color.a > 0 do text_field_set_text_color(label, (^AK.Color)(canvas_color(h.label.style.color)))
	// NSTextAlignment: natural 4; center / right are 1 / 2 on arm64 (iOS's values), 2 / 1 on x86_64.
	align := [Text_Align]NS.Integer{.Start = 4, .Center = ODIN_ARCH == .arm64 ? 1 : 2, .End = ODIN_ARCH == .arm64 ? 2 : 1}
	send(nil, label, "setAlignment:", align[h.label.align])
	if h.label.wrap {
		cell := send(^NS.Object, label, "cell")
		send(nil, cell, "setWraps:", NS.BOOL(true))
		send(nil, label, "setLineBreakMode:", NS.Integer(0)) // NSLineBreakByWordWrapping
		send(nil, label, "setMaximumNumberOfLines:", NS.Integer(0))
		send(nil, label, "setPreferredMaxLayoutWidth:", NS.Float(1e6)) // natural size: one line per "\n"
	}
	objc_own(label)->retain()

	h.root = View(label)
}

@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text in parts do text_field_set_string((^Text_Field)(h.root), ns_string(h.label.text))
}

@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	cell := send(^NS.Object, (^NS.Object)(h.root), "cell")
	size := send(NS.Size, cell, "cellSizeForBounds:", NS.Rect{size = {NS.Float(width), 1e6}})
	return f64(size.height)
}
