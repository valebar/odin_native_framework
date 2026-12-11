#+build js
#+private
package nv

import "core:fmt"

// Web button backend: a <button>, in the accent color when the theme sets one (as on GTK). The
// other kinds are classes over it (nv.css), their colour `--nv-btn` inline; an icon is Material's
// SVG before a span holding the title (`h.target`).

@(private)
_button_init :: proc(h: ^Button_State) {
	b := h.button
	class := "nv-button"
	switch b.kind {
	case .Default:  if g_theme.accent.a > 0 do class = "nv-button nv-accent"
	case .Filled:   class = "nv-button nv-filled"
	case .Text:     class = "nv-button nv-flat"
	case .Outlined: class = "nv-button nv-outlined"
	case .Icon:     class = "nv-button nv-icon"
	}
	button := web_create("button", class)
	js_attr(button, "type", "button")
	web_style_text(button, b.style)
	if b.kind == .Icon && b.style.size > 0 do js_style(button, "--nv-isz", fmt.tprintf("%vpx", b.style.size)) // the icon at the style's size
	if b.icon != .None {
		js_class(button, "nv-with-icon", true)
		js_icon(button, i32(b.icon))
		title := web_create("span")
		js_append(button, title)
		h.target = rawptr(uintptr(title))
	}
	js_listen(button, .Button, h, 0)
	h.root = web_view(button)
	h.control = rawptr(uintptr(button))
	_button_update(h, ~{})
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	if .Title in parts do js_text(h.target != nil ? Web_Id(uintptr(h.target)) : web_id(h.root), h.button.title)
	if .Enabled in parts do js_disabled(web_id(h.root), b32(h.disabled))
	if .Color in parts { // an Icon's colour over its style's; the others' through --nv-btn
		b := h.button
		id := web_id(h.root)
		switch b.kind {
		case .Default: js_style(id, "color", b.color.a > 0 ? web_color(b.color) : b.style.color.a > 0 ? web_color(b.style.color) : "")
		case .Icon:    js_style(id, "color", b.color.a > 0 ? web_color(b.color) : b.style.color.a > 0 ? web_color(b.style.color) : "")
		case .Filled, .Text, .Outlined: js_style(id, "--nv-btn", b.color.a > 0 ? web_color(b.color) : "")
		}
	}
}
