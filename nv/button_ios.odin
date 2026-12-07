#+build darwin:ios
#+private
package nv

// iOS button backend: a system UIButton; target-action delivers TouchUpInside to an
// NVButtonTarget object. A custom font goes on the title label (a system button has no
// UIButtonConfiguration, so the label's font is honoured).

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

@(private) button_class: NS.Class

@(private)
_button_init :: proc(h: ^Button_State) {
	button := ui_button_system() // autoreleased
	objc_own(button)->retain()
	s := h.button.style
	if style_sets_font(s) {
		title_label := send(^NS.Object, button, "titleLabel")
		send(nil, title_label, "setFont:", apple_font(s, font_point_size(send(^NS.Object, title_label, "font")), false))
	}
	if s.color.a > 0 do send(nil, button, "setTitleColor:forState:", canvas_color(s.color), UI_CONTROL_STATE_NORMAL)

	t := objc_own(button_target_alloc(h)) // not retained by the button; lives as long as the handle's scope
	ui_control_add_target(button, t, intrinsics.objc_find_selector("nvClick:"), UI_CONTROL_EVENT_TOUCH_UP_INSIDE)

	h.root = View(button)
	h.control = button
	h.target = t
	_button_update(h, ~{})
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	if .Title in parts do ui_button_set_title((^UI_Button)(h.control), ns_string(h.button.title))
}

@(private)
button_target_alloc :: proc(h: ^Button_State) -> NS.id {
	cls := objc_class(&button_class, "NVButtonTarget", "NSObject", {
		{"nvClick:", auto_cast button_clicked, "v@:@"},
	})
	return objc_alloc_with_handle(cls, h)
}

@(private)
button_clicked :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Button_State)
	context = h.ctx
	button_notify(h)
}
