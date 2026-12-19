#+build js
#+private
package nv

// Web input backend: an <input type=text> (password when secure; the keyboard is an inputmode, see
// js_input_kind in nv.js). Its `input` event reports the user's edits only (a value set from code
// fires nothing, h.silent is moot) and Enter submits. `lines` > 1: a <textarea> that many rows high,
// which wraps and takes Enter as a newline (no submit).

import "core:fmt"
import "core:strings"

@(private)
_input_init :: proc(h: ^Input_State) {
	multi := h.input.lines > 1 && !h.input.secure
	field: Web_Id
	if multi {
		field = web_create("textarea", "nv-input nv-textarea")
		js_attr(field, "rows", fmt.tprint(h.input.lines))
		js_attr(field, "enterkeyhint", "enter")
	} else {
		field = web_create("input", "nv-input")
		js_attr(field, "type", "text")
		js_attr(field, "enterkeyhint", "done")
	}
	js_attr(field, "autocomplete", "off")
	if h.input.keyboard != .Text || h.input.secure do js_input_kind(field, h.input.keyboard, b32(h.input.secure))
	if h.input.placeholder != "" do js_attr(field, "placeholder", h.input.placeholder)
	js_set_value(field, h.input.text)
	web_style_text(field, h.input.style)
	if h.input.plain {
		js_style(field, "border", "none")
		js_style(field, "background", "transparent")
		js_style(field, "outline", "none")
	}
	js_listen(field, .Input_Change, h, 0)
	if !multi do js_listen(field, .Input_Submit, h, 0)
	h.root = web_view(field)
	h.field = rawptr(uintptr(field))
}

@(private)
_input_text :: proc(h: ^Input_State, allocator := context.allocator) -> string {
	field := Web_Id(uintptr(h.field))
	buf: [256]u8
	n := js_value(field, buf[:])
	if n <= len(buf) do return strings.clone(string(buf[:n]), allocator)
	big := make([]u8, n, allocator)
	js_value(field, big)
	return string(big)
}

@(private)
_input_set_text :: proc(h: ^Input_State, text: string) {
	js_set_value(Web_Id(uintptr(h.field)), text)
}

// focus() (the soft keyboard follows when called from a tap), then the selection.
@(private)
_input_focus :: proc(h: ^Input_State, select_all: bool) {
	js_input_focus(Web_Id(uintptr(h.field)), b32(select_all))
}

@(private)
_input_unfocus :: proc(h: ^Input_State) {
	js_blur(Web_Id(uintptr(h.field)))
}

@(private)
_input_focused :: proc(h: ^Input_State) -> bool {
	return bool(js_focused(Web_Id(uintptr(h.field))))
}
