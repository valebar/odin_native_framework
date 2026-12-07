#+build js
#+private
package nv

// Web button backend: a <button>, in the accent color when the theme sets one (as on GTK).

@(private)
_button_init :: proc(h: ^Button_State) {
	button := web_create("button", g_theme.accent.a > 0 ? "nv-button nv-accent" : "nv-button")
	js_attr(button, "type", "button")
	web_style_text(button, h.button.style)
	js_listen(button, .Button, h, 0)
	h.root = web_view(button)
	h.control = rawptr(uintptr(button))
	_button_update(h, ~{})
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	if .Title in parts do js_text(web_id(h.root), h.button.title)
}
