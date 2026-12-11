#+build darwin:default
#+private
package nv

// macOS button backend: a bezel push button (NSButton buttonWithTitle:target:action:) whose
// action goes to an NVButtonTarget object. A custom font goes on the button (NSControl setFont:);
// the push bezel keeps its height, so a large size clips.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private) button_class: NS.Class

@(private)
_button_init :: proc(h: ^Button_State) {
	t := objc_own(button_target_alloc(h)) // weak target; lives as long as the handle's scope
	b := h.button
	action := intrinsics.objc_find_selector("nvClick:")
	button: ^Button_View
	if b.kind == .Default {
		button = button_push(ns_string(b.title), t, action) // autoreleased
	} else if b.kind == .Icon { // borderless at its content's size: the app's box sizes it
		cls := objc_class(&icon_button_class, "NVIconButton", "NSButton", {})
		button = send(^Button_View, (^NS.Object)(rawptr(cls)), "buttonWithTitle:target:action:", ns_string(b.title), t, action)
		send(nil, button, "setBordered:", NS.BOOL(false))
	} else { // drawn through its layer: a fill or a frame, the title tinted
		cls := objc_class(&styled_button_class, "NVStyledButton", "NSButton", {
			{"intrinsicContentSize", auto_cast styled_button_size, "{CGSize=dd}@:"},
		})
		button = send(^Button_View, (^NS.Object)(rawptr(cls)), "buttonWithTitle:target:action:", ns_string(b.title), t, action)
	}
	objc_own(button)->retain() // *_create returns owned views
	s := b.style
	size := font_point_size(send(^NS.Object, button, "font"))
	if style_sets_font(s) do send(nil, button, "setFont:", apple_font(s, size, false))
	if b.kind != .Default && b.kind != .Icon {
		send(nil, button, "setBordered:", NS.BOOL(false))
		send(nil, button, "setWantsLayer:", NS.BOOL(true))
		send(nil, send(^NS.Object, button, "layer"), "setCornerRadius:", NS.Float(6))
	}
	button_colors(button, b)
	if img := button_symbol(b.icon, b.kind == .Icon ? (s.size > 0 ? s.size : ICON_BUTTON_SYMBOL) : size); img != nil {
		send(nil, button, "setImage:", img)
		send(nil, button, "setImagePosition:", NS.Integer(b.title == "" ? 1 : 2)) // NSImageOnly / NSImageLeft
		send(nil, button, "setImageHugsTitle:", NS.BOOL(true)) // beside the title in a wide button
	}

	h.root = View(button)
	h.control = button
	h.target = t
}

@(private = "file") styled_button_class: NS.Class
@(private = "file") ICON_BUTTON_SYMBOL :: 20 // pt: an SF Symbol as tall as Material's 24 px icon
@(private = "file") icon_button_class: NS.Class

// The kind's colours from `b.color` (else the accent) and the style's colour; again on a change.
@(private = "file")
button_colors :: proc(button: ^Button_View, b: Button) {
	accent := g_theme.accent.a > 0 ? canvas_color(g_theme.accent) : send(^NS.Object, objc_class_object("NSColor"), "controlAccentColor")
	color := b.color.a > 0 ? canvas_color(b.color) : accent
	switch b.kind {
	case .Default:
		if g_theme.accent.a > 0 do send(nil, button, "setBezelColor:", accent)
		send(nil, button, "setContentTintColor:", b.color.a > 0 ? color : (^NS.Object)(nil)) // nil: the system's again
	case .Icon: // the label colour unless one is given
		send(nil, button, "setContentTintColor:", b.color.a > 0 ? color : send(^NS.Object, objc_class_object("NSColor"), "labelColor"))
	case .Filled, .Text, .Outlined:
		layer := send(^NS.Object, button, "layer")
		cg := send(rawptr, color, "CGColor")
		if b.kind == .Filled {
			send(nil, layer, "setBackgroundColor:", cg)
			send(nil, button, "setContentTintColor:", send(^NS.Object, objc_class_object("NSColor"), "whiteColor"))
		} else {
			send(nil, button, "setContentTintColor:", color)
		}
		if b.kind == .Outlined {
			send(nil, layer, "setBorderWidth:", NS.Float(1))
			send(nil, layer, "setBorderColor:", cg)
		}
	}
	if b.style.color.a > 0 && !(b.kind == .Icon && b.color.a > 0) do send(nil, button, "setContentTintColor:", canvas_color(b.style.color))
}

// A styled button's size: the borderless title's, padded like a push button.
@(private = "file")
styled_button_size :: proc "c" (self: NS.id, cmd: NS.SEL) -> NS.Size {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(styled_button_class)}
	size := (proc "c" (^OBJC.objc_super, NS.SEL) -> NS.Size)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd)
	return {size.width + 24, max(size.height + 8, 28)}
}

// The icon as an SF Symbol at the title's size; nil for none.
@(private = "file")
button_symbol :: proc(icon: Icon, size: f64) -> ^NS.Object {
	name := sf_symbol_names[icon]
	if name == "" do return nil
	img := send(^NS.Object, objc_class_object("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", ns_string(name), (^NS.String)(nil))
	if img == nil do return nil
	cfg := send(^NS.Object, objc_class_object("NSImageSymbolConfiguration"), "configurationWithPointSize:weight:", NS.Float(size), NS.Float(0))
	return send(^NS.Object, img, "imageWithSymbolConfiguration:", cfg)
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	if .Title in parts do button_set_title_ns((^Button_View)(h.control), ns_string(h.button.title))
	if .Color in parts do button_colors((^Button_View)(h.control), h.button)
	if .Enabled in parts {
		send(nil, (^NS.Object)(h.control), "setEnabled:", NS.BOOL(!h.disabled))
		if h.button.kind != .Default do send(nil, (^NS.Object)(h.control), "setAlphaValue:", NS.Float(h.disabled ? 0.38 : 1)) // the layer's fill greys too
	}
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
