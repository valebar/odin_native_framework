#+build darwin:ios
#+private
package nv

// iOS input backend: a rounded UITextField. UIControl target-action delivers the edits
// (EditingChanged) and Return (EditingDidEndOnExit, which also dismisses the keyboard) to an
// NVInputTarget object. setText: sends no events. The number pads have no Return key.
// `lines` > 1: an NVTextView (UITextView, `lines` high, wrapping, Return a newline) whose delegate
// gets textViewDidChange:, with a UILabel over it as the placeholder.

import "base:intrinsics"
import "core:strings"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private) input_class: NS.Class
@(private = "file") text_view_class, text_view_delegate_class: NS.Class
@(private = "file") PLACEHOLDER_TAG :: NS.Integer(0x6e76)

// UIKeyboardType by Keyboard; Text and Sentences keep the default keyboard.
@(private) input_keyboard_types := [Keyboard]NS.Integer{
	.Text          = 0,
	.Sentences     = 0,
	.Number        = 4, // NumberPad
	.Signed_Number = 2, // NumbersAndPunctuation: the number pad has no minus
	.Decimal       = 8, // DecimalPad
}

@(private)
_input_init :: proc(h: ^Input_State) {
	if h.input.lines > 1 && !h.input.secure {
		text_view_init(h)
		return
	}
	field := objc_own(ui_text_field_new())
	ui_text_field_set_border_style(field, h.input.plain ? UI_TEXT_BORDER_STYLE_NONE : UI_TEXT_BORDER_STYLE_ROUNDED_RECT)
	ui_text_field_set_return_key_type(field, UI_RETURN_KEY_DONE)
	ui_text_field_set_text(field, ns_string(h.input.text))
	if h.input.placeholder != "" do ui_text_field_set_placeholder(field, ns_string(h.input.placeholder))
	s := h.input.style
	if style_sets_font(s) do send(nil, field, "setFont:", apple_font(s, font_point_size(send(^NS.Object, field, "font")), false))
	if s.color.a > 0 do send(nil, field, "setTextColor:", canvas_color(s.color))
	// .Text keeps UITextField's defaults (which capitalize sentences already)
	if h.input.keyboard != .Text do send(nil, field, "setKeyboardType:", input_keyboard_types[h.input.keyboard])
	if h.input.keyboard == .Sentences do send(nil, field, "setAutocapitalizationType:", UI_TEXT_AUTOCAPITALIZATION_SENTENCES)
	if h.input.secure do send(nil, field, "setSecureTextEntry:", NS.BOOL(true))

	t := objc_own(input_target_alloc(h)) // not retained by the field; lives as long as the handle's scope
	ui_control_add_target(field, t, intrinsics.objc_find_selector("nvChanged:"), UI_CONTROL_EVENT_EDITING_CHANGED)
	ui_control_add_target(field, t, intrinsics.objc_find_selector("nvSubmit:"), UI_CONTROL_EVENT_EDITING_DID_END_ON_EXIT)

	h.root = View(field)
	h.field = field
	h.delegate = t
}

@(private)
_input_text :: proc(h: ^Input_State, allocator := context.allocator) -> string {
	s := send(^NS.String, (^NS.Object)(h.field), "text") // a UITextField or a UITextView
	return s == nil ? "" : strings.clone(s->odinString(), allocator)
}

@(private)
_input_set_text :: proc(h: ^Input_State, text: string) {
	send(nil, (^NS.Object)(h.field), "setText:", ns_string(text))
	if h.input.lines > 1 && !h.input.secure do text_view_placeholder_sync((^NS.Object)(h.field))
}

@(private)
input_target_alloc :: proc(h: ^Input_State) -> NS.id {
	cls := objc_class(&input_class, "NVInputTarget", "NSObject", {
		{"nvChanged:", auto_cast input_changed, "v@:@"},
		{"nvSubmit:", auto_cast input_submit, "v@:@"},
	})
	return objc_alloc_with_handle(cls, h)
}

@(private)
input_changed :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Input_State)
	context = h.ctx
	input_notify(h, h.input.on_change)
}

@(private)
input_submit :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Input_State)
	context = h.ctx
	input_notify(h, h.input.on_submit)
}

@(private)
_input_unfocus :: proc(h: ^Input_State) {
	ui_view_end_editing((^UI_View)(h.field))
}

@(private)
_input_focused :: proc(h: ^Input_State) -> bool {
	return bool(send(NS.BOOL, (^NS.Object)(h.field), "isFirstResponder"))
}

// The caret lands at the end. A selectAll: right after becomeFirstResponder may be dropped while
// the keyboard comes up, so it runs from the next turn of the main queue (the field retained).
@(private)
_input_focus :: proc(h: ^Input_State, select_all: bool) {
	field := (^NS.Object)(h.field)
	if !send(NS.BOOL, field, "becomeFirstResponder") || !select_all do return
	send(nil, field, "retain")
	dispatch_async_f(&_dispatch_main_q, field, input_select_all)
}

@(private)
input_select_all :: proc "c" (data: rawptr) {
	field := (^NS.Object)(data)
	if send(NS.BOOL, field, "isFirstResponder") do send(nil, field, "selectAll:", NS.id(nil))
	send(nil, field, "release")
}

// ---- Multi-line ----

@(private = "file")
text_view_init :: proc(h: ^Input_State) {
	cls := objc_class(&text_view_class, "NVTextView", "UITextView", {
		{"intrinsicContentSize", auto_cast text_view_size, "{CGSize=dd}@:"},
		{"traitCollectionDidChange:", auto_cast text_view_traits, "v@:@"},
	})
	tv := objc_own(send(^UI_View, send(^NS.Object, (^NS.Object)(rawptr(cls)), "alloc"), "initWithFrame:", NS.Rect{}))
	s := h.input.style
	font := apple_font(s, 17, false)
	send(nil, tv, "setFont:", font)
	send(nil, tv, "setTextColor:", s.color.a > 0 ? canvas_color(s.color) : send(^NS.Object, UI_Color, "labelColor"))
	send(nil, tv, "setText:", ns_string(h.input.text))
	if h.input.keyboard != .Text do send(nil, tv, "setKeyboardType:", input_keyboard_types[h.input.keyboard])
	if h.input.keyboard == .Sentences do send(nil, tv, "setAutocapitalizationType:", UI_TEXT_AUTOCAPITALIZATION_SENTENCES)
	if h.input.plain {
		send(nil, tv, "setBackgroundColor:", NS.id(nil))
	} else { // a rounded field's frame
		ui_view_set_corner_radius(tv, 6)
		text_view_border(tv)
	}
	if h.input.placeholder != "" {
		ph := objc_own(ui_label_new())
		ui_label_set_text(ph, ns_string(h.input.placeholder))
		ui_label_set_font(ph, (^UI_Font)(font))
		send(nil, ph, "setTextColor:", send(^NS.Object, UI_Color, "placeholderTextColor"))
		send(nil, ph, "setTag:", PLACEHOLDER_TAG)
		send(nil, ph, "setUserInteractionEnabled:", NS.BOOL(false))
		inset := send(UI_Edge_Insets, tv, "textContainerInset")
		pad := send(NS.Float, send(^NS.Object, tv, "textContainer"), "lineFragmentPadding")
		size := send(NS.Size, ph, "intrinsicContentSize")
		send(nil, ph, "setFrame:", NS.Rect{{inset.left + pad, inset.top}, size})
		ui_view_add_subview(tv, ph)
		text_view_placeholder_sync(tv)
	}

	dcls := objc_class(&text_view_delegate_class, "NVTextViewDelegate", "NSObject", {
		{"textViewDidChange:", auto_cast text_view_changed, "v@:@"},
	}, {"UITextViewDelegate"})
	d := objc_own(objc_alloc_with_handle(dcls, h))
	send(nil, tv, "setDelegate:", d) // weak; the delegate lives as long as the handle's scope
	objc_clear_delegate_on_dispose(tv)

	h.root = View(tv)
	h.field = tv
	h.delegate = d
}

// `lines` lines of the font plus the insets; no width of its own (160, a Column stretches it).
@(private = "file")
text_view_size :: proc "c" (self: NS.id, _: NS.SEL) -> NS.Size {
	tv := (^NS.Object)(self)
	d := send(NS.id, tv, "delegate")
	lines := d != nil ? objc_handle(d, Input_State).input.lines : 1
	inset := send(UI_Edge_Insets, tv, "textContainerInset")
	line := send(NS.Float, send(^NS.Object, tv, "font"), "lineHeight")
	return {160, NS.Float(lines) * line + inset.top + inset.bottom}
}

// A CGColor doesn't follow the appearance: set again on a trait change.
@(private = "file")
text_view_traits :: proc "c" (self: NS.id, cmd: NS.SEL, previous: NS.id) {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(text_view_class)}
	(proc "c" (^OBJC.objc_super, NS.SEL, NS.id))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, previous)
	if send(NS.Float, send(^NS.Object, (^NS.Object)(self), "layer"), "borderWidth") > 0 do text_view_border((^UI_View)(self)) // not a plain one
}

@(private = "file")
text_view_border :: proc "c" (tv: ^UI_View) {
	c := send(^UI_Color, UI_Color, "systemGray4Color")
	ui_view_set_layer_border(tv, send(^UI_Color, c, "resolvedColorWithTraitCollection:", send(^NS.Object, tv, "traitCollection")), 1)
}

@(private = "file")
text_view_placeholder_sync :: proc "c" (tv: ^NS.Object) {
	ph := send(^NS.Object, tv, "viewWithTag:", PLACEHOLDER_TAG)
	if ph == nil do return
	n := send(NS.UInteger, send(^NS.String, tv, "text"), "length")
	send(nil, ph, "setHidden:", NS.BOOL(n > 0))
}

@(private = "file")
text_view_changed :: proc "c" (self: NS.id, _: NS.SEL, tv: NS.id) {
	h := objc_handle(self, Input_State)
	context = h.ctx
	text_view_placeholder_sync((^NS.Object)(tv))
	input_notify(h, h.input.on_change)
}
