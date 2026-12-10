#+build js
#+private
package nv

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
	}
	button := web_create("button", class)
	js_attr(button, "type", "button")
	if b.color.a > 0 do js_style(button, b.kind == .Default ? "color" : "--nv-btn", web_color(b.color))
	web_style_text(button, b.style)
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
}
