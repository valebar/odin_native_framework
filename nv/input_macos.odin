#+build darwin:default
#+private
package nv

// macOS input backend: an editable NSTextField (an NSSecureTextField for `secure`; the keyboard
// kind does not apply). Its delegate (NVInputDelegate) gets controlTextDidChange: for every edit
// and control:textView:doCommandBySelector: for Return (insertNewline:). setStringValue: sends no
// change notification. A plain field is one line high, centred in a box (NVInputBox) that sends
// its clicks to the field: AppKit puts a borderless field's text at the top of its frame, and the
// field editor's clip view takes the whole frame whatever the cell asks for.

import "base:intrinsics"
import "core:strings"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"
import AK "vendor:darwin/AppKit"

@(private) input_class: NS.Class
@(private) input_box_class: NS.Class

@(private)
_input_init :: proc(h: ^Input_Handle) {
	text := ns_string(h.input.text)
	field := h.input.secure ? secure_text_field_editable(text) : text_field_editable(text) // autoreleased; *_create returns owned views
	objc_own(field)->retain()
	if h.input.placeholder != "" do text_field_set_placeholder(field, ns_string(h.input.placeholder))
	s := h.input.style
	if style_sets_font(s) do text_field_set_font(field, (^NS_Font)(apple_font(s, font_point_size(send(^NS.Object, field, "font")), false)))
	if s.color.a > 0 do text_field_set_text_color(field, (^AK.Color)(canvas_color(s.color)))
	if h.input.plain {
		send(nil, field, "setBezeled:", NS.BOOL(false))
		send(nil, field, "setBordered:", NS.BOOL(false))
		send(nil, field, "setDrawsBackground:", NS.BOOL(false))
		send(nil, field, "setFocusRingType:", NS.UInteger(1)) // NSFocusRingTypeNone
	}

	d := objc_own(input_delegate_alloc(h))
	text_field_set_delegate(field, d) // weak; the delegate lives as long as the handle's scope
	objc_clear_delegate_on_dispose(field)

	h.root = View(field)
	if h.input.plain do h.root = View(input_box_new(field))
	h.field = field
	h.delegate = d
}

@(private)
_input_text :: proc(h: ^Input_Handle, allocator := context.allocator) -> string {
	return strings.clone(text_field_string((^Text_Field)(h.field))->odinString(), allocator)
}

@(private)
_input_set_text :: proc(h: ^Input_Handle, text: string) {
	text_field_set_string((^Text_Field)(h.field), ns_string(text))
}

@(private)
input_delegate_alloc :: proc(h: ^Input_Handle) -> NS.id {
	cls := objc_class(&input_class, "NVInputDelegate", "NSObject", {
		{"controlTextDidChange:", auto_cast input_did_change, "v@:@"},
		{"control:textView:doCommandBySelector:", auto_cast input_do_command, "B@:@@:"},
	})
	return objc_alloc_with_handle(cls, h)
}

@(private)
input_did_change :: proc "c" (self: NS.id, _: NS.SEL, _: ^NS.Notification) {
	h := objc_handle(self, Input_Handle)
	context = h.ctx
	input_notify(h, h.input.on_change)
}

// Returns false so the field still handles the command (Return ends editing and selects the text).
@(private)
input_do_command :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id, _: NS.id, command: NS.SEL) -> NS.BOOL {
	h := objc_handle(self, Input_Handle)
	context = h.ctx
	if command == intrinsics.objc_find_selector("insertNewline:") do input_notify(h, h.input.on_submit)
	return false
}

// Becoming first responder selects the whole text (NSTextField's own behaviour), so without
// select_all the field editor's caret goes to the end.
@(private)
_input_focus :: proc(h: ^Input_Handle, select_all: bool) {
	field := (^NS.Object)(h.field)
	window := send(^NS.Object, field, "window")
	if window == nil || !send(NS.BOOL, window, "makeFirstResponder:", field) do return
	editor := send(^NS.Object, field, "currentEditor")
	if editor == nil do return
	n := send(NS.UInteger, send(^NS.Object, editor, "string"), "length")
	send(nil, editor, "setSelectedRange:", select_all ? NS.Range{0, n} : NS.Range{n, 0})
}

// The plain field's box: the field across it, one line high and centred.
@(private)
input_box_new :: proc(field: ^Text_Field) -> ^AK.View {
	cls := objc_class(&input_box_class, "NVInputBox", "NSView", {{"hitTest:", auto_cast input_box_hit, "@@:{CGPoint=dd}"}})
	box := objc_own(send(^AK.View, (^NS.Object)(OBJC.class_createInstance(cls, 0)), "initWithFrame:", NS.Rect{}))
	view := (^AK.View)(field)
	view_set_translates_autoresizing_mask(view, false)
	box->addSubview(view)
	layout_anchor_equal(anchor_leading(view), anchor_leading(box))
	layout_anchor_equal(anchor_trailing(view), anchor_trailing(box))
	layout_anchor_equal(anchor_center_y(view), anchor_center_y(box))
	// At least the field's height, and that high unless its parent stretches it.
	layout_anchor_at_most(anchor_top(box), anchor_top(view), 0)
	layout_anchor_at_most(anchor_bottom(view), anchor_bottom(box), 0)
	layout_anchor_equal_priority(anchor_height(box), anchor_height(view), LAYOUT_PRIORITY_FITTING)
	return box
}

// A click in the box above or below the line is the field's.
@(private)
input_box_hit :: proc "c" (self: NS.id, cmd: NS.SEL, p: NS.Point) -> NS.id {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(OBJC.object_getClass(self))}
	hit := (proc "c" (^OBJC.objc_super, NS.SEL, NS.Point) -> NS.id)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, p)
	if hit != self do return hit
	subs := send(^NS.Array, (^NS.Object)(self), "subviews")
	return send(NS.UInteger, subs, "count") > 0 ? send(NS.id, subs, "objectAtIndex:", NS.UInteger(0)) : hit
}
