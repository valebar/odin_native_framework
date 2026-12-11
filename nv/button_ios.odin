#+build darwin:ios
#+private
package nv

// iOS button backend: a system UIButton for the Default kind, else a UIButtonConfiguration one
// (filled / plain, an Outlined frame as the background's stroke) that UIKit greys when disabled;
// target-action delivers TouchUpInside to an NVButtonTarget object. A Default button's custom
// font goes on the title label, a configured one's in its attributed title.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

@(private) button_class: NS.Class

@(private)
_button_init :: proc(h: ^Button_State) {
	b := h.button
	s := b.style
	button := ui_button_system() // autoreleased; a configured kind gets its configuration from _button_update
	if b.kind == .Default {
		title_label := send(^NS.Object, button, "titleLabel")
		size := font_point_size(send(^NS.Object, title_label, "font"))
		if style_sets_font(s) do send(nil, title_label, "setFont:", apple_font(s, size, false))
		if b.color.a > 0 do send(nil, button, "setTintColor:", canvas_color(b.color))
		if s.color.a > 0 do send(nil, button, "setTitleColor:forState:", canvas_color(s.color), UI_CONTROL_STATE_NORMAL)
		if img := button_symbol(b.icon, size); img != nil {
			send(nil, button, "setImage:forState:", img, UI_CONTROL_STATE_NORMAL)
			send(nil, button, "setTitleEdgeInsets:", UI_Edge_Insets{0, 6, 0, -6}) // 6pt after the icon
			send(nil, button, "setContentEdgeInsets:", UI_Edge_Insets{0, 0, 0, 6})
		}
	}
	objc_own(button)->retain()

	t := objc_own(button_target_alloc(h)) // not retained by the button; lives as long as the handle's scope
	ui_control_add_target(button, t, intrinsics.objc_find_selector("nvClick:"), UI_CONTROL_EVENT_TOUCH_UP_INSIDE)

	h.root = View(button)
	h.control = button
	h.target = t
	_button_update(h, ~{})
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	button := (^UI_Button)(h.control)
	if .Enabled in parts do send(nil, button, "setEnabled:", NS.BOOL(!h.disabled))
	if h.button.kind == .Default {
		if .Title in parts do ui_button_set_title(button, ns_string(h.button.title))
		if .Color in parts do send(nil, button, "setTintColor:", h.button.color.a > 0 ? canvas_color(h.button.color) : nil)
	} else if parts != {} { // rebuilt from the handle: the title and the frame's color follow it
		cfg := button_config(h)
		send(nil, button, "setConfiguration:", cfg)
		send(nil, cfg, "release")
	}
}

// A Filled / Text / Outlined button's configuration from the handle. Owned (+1).
@(private = "file")
button_config :: proc(h: ^Button_State) -> ^NS.Object {
	b := h.button
	s := b.style
	cls := objc_class_object("UIButtonConfiguration")
	cfg := b.kind == .Filled ? send(^NS.Object, cls, "filledButtonConfiguration") : send(^NS.Object, cls, "plainButtonConfiguration")
	cfg = send(^NS.Object, cfg, "copy")
	send(nil, cfg, "setCornerStyle:", NS.Integer(b.kind == .Icon ? 4 : 2)) // Capsule (a round highlight) / Medium
	if b.kind == .Icon do send(nil, cfg, "setContentInsets:", NS_Directional_Edge_Insets{}) // the content alone

	color := b.color.a > 0 ? canvas_color(b.color) : nil // nil: the tint (the theme's accent)
	foreground := color
	if b.kind == .Filled {
		if color != nil do send(nil, cfg, "setBaseBackgroundColor:", color)
		foreground = canvas_color({1, 1, 1, 1})
	}
	if s.color.a > 0 do foreground = canvas_color(s.color)
	if b.kind == .Icon { // its colour, else the style's, else the label colour
		foreground = color if color != nil else s.color.a > 0 ? canvas_color(s.color) : send(^NS.Object, UI_Color, "labelColor")
	}
	if foreground != nil do send(nil, cfg, "setBaseForegroundColor:", foreground)
	if b.kind == .Outlined {
		bg := send(^NS.Object, send(^NS.Object, cfg, "background"), "copy")
		stroke := color if color != nil else send(^NS.Object, UI_Color, "tintColor")
		if h.disabled do stroke = send(^NS.Object, UI_Color, "tertiaryLabelColor")
		send(nil, bg, "setStrokeColor:", stroke)
		send(nil, bg, "setStrokeWidth:", NS.Float(1))
		send(nil, cfg, "setBackground:", bg)
		send(nil, bg, "release")
	}

	title := ns_string(b.title)
	font := apple_font(s, 17, false) // UIButtonConfiguration's title font
	if style_sets_font(s) {
		keys := [1]^NS.Object{NS.AT("NSFont")}
		values := [1]^NS.Object{font}
		attrs := NS.Dictionary.dictionaryWithObjects((^NS.id)(&values[0]), (^^NS.Copying)(&keys[0]), 1)
		str := send(^NS.Object, send(^NS.Object, objc_class_object("NSAttributedString"), "alloc"), "initWithString:attributes:", title, attrs)
		send(nil, cfg, "setAttributedTitle:", str)
		send(nil, str, "release")
	} else {
		send(nil, cfg, "setTitle:", title)
	}
	if name := sf_symbol_names[b.icon]; name != "" {
		send(nil, cfg, "setImage:", ui_image_system(ns_string(name)))
		send(nil, cfg, "setImagePadding:", NS.Float(6))
		symbol := b.kind == .Icon ? send(^NS.Object, objc_class_object("UIImageSymbolConfiguration"), "configurationWithPointSize:", NS.Float(s.size > 0 ? s.size : 20)) : send(^NS.Object, objc_class_object("UIImageSymbolConfiguration"), "configurationWithFont:scale:", font, NS.Integer(1)) // an Icon's at Material's size / UIImageSymbolScaleSmall
		send(nil, cfg, "setPreferredSymbolConfigurationForImage:", symbol)
	}
	return cfg
}

// UIKit's NSDirectionalEdgeInsets.
@(private = "file")
NS_Directional_Edge_Insets :: struct {
	top, leading, bottom, trailing: f64,
}

// The icon as an SF Symbol at the title's size; nil for none.
@(private = "file")
button_symbol :: proc(icon: Icon, size: f64) -> ^NS.Object {
	name := sf_symbol_names[icon]
	if name == "" do return nil
	img := ui_image_system(ns_string(name))
	if img == nil do return nil
	cfg := send(^NS.Object, objc_class_object("UIImageSymbolConfiguration"), "configurationWithPointSize:", NS.Float(size))
	return send(^NS.Object, img, "imageWithSymbolConfiguration:", cfg)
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
