#+build darwin:ios
#+private
package nv

// iOS stock controls (controls.odin): a UISwitch for a switch and a checkbox (iOS has no checkbox),
// in an NVToggleRow beside its label, if any, sized to the switch's frame (its alignment rect is
// narrower: a Container would clip its end); a radio as an NVRadioRow control (the label, then iOS's
// selection mark: an empty circle, filled with a check while on); a UIButton whose UIMenu picks the option (changesSelectionAsPrimaryAction);
// an NVSlider UISlider; UISegmentedControl; and the popup menu as a UIAlertController action sheet
// (a popover at the anchor on iPad). Control events go to target objects holding the handle.

import "base:intrinsics"
import "core:fmt"
import "core:strconv"
import "core:strings"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private = "file") toggle_target_class, toggle_row_class, radio_row_class, slider_target_class, slider_class, segmented_target_class: NS.Class
@(private = "file") select_block, menu_block: ^NS.Block // the UIAction / UIAlertAction handlers, for the run

@(private = "file") TOGGLE_GAP :: 12

// ---- Toggle ----

_toggle_init :: proc(h: ^Toggle_State) {
	cls := objc_class(&toggle_target_class, "NVToggleTarget", "NSObject", {
		{"nvToggle:", auto_cast toggle_changed, "v@:@"},
		{"nvRadio:", auto_cast radio_tapped, "v@:@"},
	})
	t := objc_own(objc_alloc_with_handle(cls, h))
	if h.toggle.kind == .Radio {
		radio_init(h, t)
		return
	}
	sw := objc_own(send(^UI_View, objc_class_object("UISwitch"), "new"))
	ui_control_add_target(sw, t, intrinsics.objc_find_selector("nvToggle:"), UI_CONTROL_EVENT_VALUE_CHANGED)
	// The label at the start, the switch at the end: a stretched toggle is a settings row.
	s := h.toggle.style
	label := objc_own(ui_label_new())
	if h.toggle.label != "" do ui_label_set_text(label, ns_string(h.toggle.label))
	ui_label_set_font(label, (^UI_Font)(apple_font(s, 17, false)))
	if s.color.a > 0 do send(nil, label, "setTextColor:", canvas_color(s.color))
	rcls := objc_class(&toggle_row_class, "NVToggleRow", "UIView", {
		{"intrinsicContentSize", auto_cast toggle_row_size, "{CGSize=dd}@:"},
		{"layoutSubviews", auto_cast toggle_row_layout, "v@:"},
	})
	row := objc_own(send(^UI_View, send(^NS.Object, (^NS.Object)(rawptr(rcls)), "alloc"), "initWithFrame:", NS.Rect{}))
	ui_view_add_subview(row, label)
	ui_view_add_subview(row, sw)
	h.root = View(row)
	h.control, h.target = sw, t
	_toggle_update(h, ~{})
}

_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	if h.toggle.kind == .Radio {
		radio_update(h, parts)
		return
	}
	sw := (^NS.Object)(h.control)
	if .On in parts do send(nil, sw, "setOn:", NS.BOOL(h.toggle.on))
	if .Enabled in parts {
		send(nil, sw, "setEnabled:", NS.BOOL(!h.disabled))
		send(nil, toggle_row_child((^NS.Object)(h.root), 0), "setEnabled:", NS.BOOL(!h.disabled))
	}
}

@(private = "file")
toggle_changed :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := objc_handle(self, Toggle_State)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	toggle_notify(h, bool(send(NS.BOOL, (^NS.Object)(sender), "isOn")))
	_toggle_update(h, {.On}) // the app may have set it back
}

@(private = "file")
toggle_row_child :: proc "c" (row: ^NS.Object, i: int) -> ^NS.Object {
	return send(^NS.Object, send(^NS.Array, row, "subviews"), "objectAtIndex:", NS.UInteger(i))
}

// A switch's frame, wider than its alignment rect (iOS 26: 63 for 61); a radio's checkmark keeps its intrinsic size.
@(private = "file")
row_control_size :: proc "c" (row, v: ^NS.Object) -> NS.Size {
	if send(NS.BOOL, row, "isKindOfClass:", toggle_row_class) do return send(NS.Size, v, "sizeThatFits:", NS.Size{})
	return send(NS.Size, v, "intrinsicContentSize")
}

// The label's size, the gap (none without a label), then the switch's (or the checkmark's).
@(private = "file")
toggle_row_size :: proc "c" (self: NS.id, _: NS.SEL) -> NS.Size {
	row := (^NS.Object)(self)
	l := send(NS.Size, toggle_row_child(row, 0), "intrinsicContentSize")
	s := row_control_size(row, toggle_row_child(row, 1))
	return {l.width + (l.width > 0 ? TOGGLE_GAP : 0) + s.width, max(l.height, s.height)}
}

@(private = "file")
toggle_row_layout :: proc "c" (self: NS.id, cmd: NS.SEL) {
	objc_send_super(self, toggle_row_class, cmd)
	row_layout((^NS.Object)(self))
}

@(private = "file")
radio_row_layout :: proc "c" (self: NS.id, cmd: NS.SEL) {
	objc_send_super(self, radio_row_class, cmd)
	row_layout((^NS.Object)(self))
}

// The label from the leading edge, the switch (or the checkmark) at the trailing one, both centred
// vertically; a switch without a label at the leading edge, like a bare switch elsewhere.
@(private = "file")
row_layout :: proc "c" (row: ^NS.Object) {
	b := send(NS.Rect, row, "bounds").size
	label, sw := toggle_row_child(row, 0), toggle_row_child(row, 1)
	l := send(NS.Size, label, "intrinsicContentSize")
	s := row_control_size(row, sw)
	x := b.width - s.width
	if l.width == 0 && send(NS.BOOL, row, "isKindOfClass:", toggle_row_class) do x = 0
	send(nil, sw, "setFrame:", NS.Rect{{x, (b.height - s.height) / 2}, s})
	send(nil, label, "setFrame:", NS.Rect{{0, (b.height - l.height) / 2}, {max(b.width - s.width - TOGGLE_GAP, 0), l.height}})
}

// A UIControl: the whole row takes the tap, the label and the checkmark take none.
@(private = "file")
radio_init :: proc(h: ^Toggle_State, t: NS.id) {
	s := h.toggle.style
	label := objc_own(ui_label_new())
	ui_label_set_text(label, ns_string(h.toggle.label))
	ui_label_set_font(label, (^UI_Font)(apple_font(s, 17, false)))
	if s.color.a > 0 do send(nil, label, "setTextColor:", canvas_color(s.color))
	check := objc_own(send(^UI_View, send(^NS.Object, objc_class_object("UIImageView"), "alloc"), "initWithImage:", ui_image_system(ns_string("circle"))))
	rcls := objc_class(&radio_row_class, "NVRadioRow", "UIControl", {
		{"intrinsicContentSize", auto_cast toggle_row_size, "{CGSize=dd}@:"},
		{"layoutSubviews", auto_cast radio_row_layout, "v@:"},
	})
	row := objc_own(send(^UI_View, send(^NS.Object, (^NS.Object)(rawptr(rcls)), "alloc"), "initWithFrame:", NS.Rect{}))
	ui_view_add_subview(row, label)
	ui_view_add_subview(row, check)
	ui_control_add_target(row, t, intrinsics.objc_find_selector("nvRadio:"), UI_CONTROL_EVENT_TOUCH_UP_INSIDE)
	send(nil, row, "setIsAccessibilityElement:", NS.BOOL(true))
	send(nil, row, "setAccessibilityLabel:", ns_string(h.toggle.label))
	h.root, h.control, h.target = View(row), row, t
	radio_update(h, ~{})
}

@(private = "file")
radio_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	row := (^NS.Object)(h.control)
	check := toggle_row_child(row, 1)
	if .On in parts {
		send(nil, check, "setImage:", ui_image_system(ns_string(h.toggle.on ? "checkmark.circle.fill" : "circle")))
		send(nil, check, "setTintColor:", h.toggle.on ? NS.id(nil) : NS.id(send(^NS.Object, objc_class_object("UIColor"), "tertiaryLabelColor"))) // nil: the window's accent
		send(nil, row, "setAccessibilityTraits:", NS.UInteger(h.toggle.on ? 1 | 8 : 1)) // button, selected
	}
	if .Enabled in parts {
		send(nil, row, "setEnabled:", NS.BOOL(!h.disabled))
		send(nil, toggle_row_child(row, 0), "setEnabled:", NS.BOOL(!h.disabled))
		send(nil, check, "setAlpha:", NS.Float(h.disabled ? 0.38 : 1))
	}
}

@(private = "file")
radio_tapped :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Toggle_State)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	toggle_notify(h, true)
	radio_update(h, {.On}) // the row has no state of its own
}

// ---- Select ----

_select_init :: proc(h: ^Select_State) {
	s := h.select.style
	cfg := send(^NS.Object, send(^NS.Object, objc_class_object("UIButtonConfiguration"), "plainButtonConfiguration"), "copy")
	if s.color.a > 0 do send(nil, cfg, "setBaseForegroundColor:", canvas_color(s.color))
	if style_sets_font(s) {
		tr := font_transformer_new(apple_font(s, 17, false))
		send(nil, cfg, "setTitleTextAttributesTransformer:", tr)
		send(nil, tr, "release")
	}
	b := send(^UI_View, objc_class_object("UIButton"), "buttonWithConfiguration:primaryAction:", cfg, NS.id(nil))
	send(nil, cfg, "release")
	objc_own(b)->retain()
	send(nil, b, "setShowsMenuAsPrimaryAction:", NS.BOOL(true))
	send(nil, b, "setContentHorizontalAlignment:", UI_CONTROL_CONTENT_HORIZONTAL_ALIGNMENT_LEADING)
	h.root, h.control = View(b), b
	_select_update(h, ~{})
}

// The menu is rebuilt for the options and the selection; an action's identifier is
// "slot:gen:index", so the shared handler finds a live handle or nothing.
_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	b := (^NS.Object)(h.control)
	if .Options in parts || .Selected in parts {
		if select_block == nil do select_block = NS.Block_createGlobalWithParam(nil, select_action, nv_heap())
		actions := make([]^NS.Object, len(h.select.options), context.temp_allocator)
		for o, i in h.select.options {
			id := ns_string(fmt.tprintf("%d:%d:%d", h.slot.index, h.slot.gen, i))
			a := send(^NS.Object, objc_class_object("UIAction"), "actionWithTitle:image:identifier:handler:", ns_string(o), NS.id(nil), id, select_block)
			if i == h.select.selected do send(nil, a, "setState:", UI_MENU_ELEMENT_STATE_ON)
			actions[i] = a
		}
		menu := send(^NS.Object, objc_class_object("UIMenu"), "menuWithChildren:", array_with_objects(raw_data(actions), len(actions)))
		if h.select.selected < 0 { // changesSelectionAsPrimaryAction would select the first: off, with a blank title
			send(nil, b, "setChangesSelectionAsPrimaryAction:", NS.BOOL(false))
			send(nil, b, "setMenu:", menu)
			cfg := send(^NS.Object, send(^NS.Object, b, "configuration"), "copy")
			send(nil, cfg, "setTitle:", ns_string(" ")) // keeps the line's height
			send(nil, cfg, "setIndicator:", UI_BUTTON_CONFIGURATION_INDICATOR_POPUP)
			send(nil, b, "setConfiguration:", cfg)
			send(nil, cfg, "release")
		} else {
			send(nil, b, "setMenu:", menu)
			send(nil, b, "setChangesSelectionAsPrimaryAction:", NS.BOOL(true))
		}
		node_remeasure(h.root) // the title is the selected option
	}
	if .Enabled in parts do send(nil, b, "setEnabled:", NS.BOOL(!h.disabled))
}

@(private = "file")
select_action :: proc "c" (_: rawptr, action: NS.id) {
	context = g_app.ctx
	callback_enter()
	defer callback_exit()
	id := send(^NS.String, (^NS.Object)(action), "identifier")
	if id == nil do return
	f := strings.split(id->odinString(), ":", context.temp_allocator)
	if len(f) != 3 do return
	slot, _ := strconv.parse_uint(f[0])
	gen, _ := strconv.parse_uint(f[1])
	i, _ := strconv.parse_int(f[2])
	h := state(Select_Handle{u32(slot), u32(gen)})
	if h == nil do return
	context = h.ctx
	select_pick_notify(h, i) // the current action's too
	_select_update(h, {.Selected}) // the app may have set it back
}

// A titleTextAttributesTransformer block that sets a font: a stack literal copied to the heap,
// where the block runtime counts its references and the dispose helper releases the font.
@(private = "file") Font_Block :: struct {
	isa:        rawptr,
	flags:      i32,
	reserved:   i32,
	invoke:     proc "c" (b: ^Font_Block, attrs: ^NS.Object) -> ^NS.Object,
	descriptor: ^Font_Block_Descriptor,
	font:       ^NS.Object,
}

@(private = "file") Font_Block_Descriptor :: struct {
	reserved, size: uint,
	copy:           proc "c" (dst, src: ^Font_Block),
	dispose:        proc "c" (b: ^Font_Block),
}

@(private = "file") font_block_descriptor := Font_Block_Descriptor{
	size    = size_of(Font_Block),
	copy    = proc "c" (dst, src: ^Font_Block) { send(nil, dst.font, "retain") },
	dispose = proc "c" (b: ^Font_Block) { send(nil, b.font, "release") },
}

// Owned (+1).
@(private = "file")
font_transformer_new :: proc(font: ^NS.Object) -> ^NS.Object {
	BLOCK_HAS_COPY_DISPOSE :: 1 << 25
	bl := Font_Block{isa = &NS._NSConcreteStackBlock, flags = BLOCK_HAS_COPY_DISPOSE, invoke = font_transform, descriptor = &font_block_descriptor, font = font}
	return send(^NS.Object, (^NS.Object)(&bl), "copy")
}

@(private = "file")
font_transform :: proc "c" (b: ^Font_Block, attrs: ^NS.Object) -> ^NS.Object {
	m := attrs != nil ? send(^NS.Object, attrs, "mutableCopy") : send(^NS.Object, objc_class_object("NSMutableDictionary"), "new")
	send(nil, m, "setObject:forKey:", b.font, NS.AT("NSFont"))
	return send(^NS.Object, m, "autorelease")
}

// ---- Slider ----

_slider_init :: proc(h: ^Slider_State) {
	cls := objc_class(&slider_target_class, "NVSliderTarget", "NSObject", {
		{"nvSlide:", auto_cast slider_moved, "v@:@"},
		{"nvSlideEnd:", auto_cast slider_ended, "v@:@"},
	})
	t := objc_own(objc_alloc_with_handle(cls, h))
	scls := objc_class(&slider_class, "NVSlider", "UISlider", {{"intrinsicContentSize", auto_cast slider_size, "{CGSize=dd}@:"}})
	sl := objc_own(send(^UI_View, send(^NS.Object, (^NS.Object)(rawptr(scls)), "alloc"), "initWithFrame:", NS.Rect{}))
	send(nil, sl, "setMinimumValue:", f32(h.slider.min))
	send(nil, sl, "setMaximumValue:", f32(h.slider.max))
	ui_control_add_target(sl, t, intrinsics.objc_find_selector("nvSlide:"), UI_CONTROL_EVENT_VALUE_CHANGED)
	ui_control_add_target(sl, t, intrinsics.objc_find_selector("nvSlideEnd:"), UI_CONTROL_EVENT_TOUCH_UP_INSIDE | UI_CONTROL_EVENT_TOUCH_UP_OUTSIDE | UI_CONTROL_EVENT_TOUCH_CANCEL)
	h.root, h.control, h.target = View(sl), sl, t
	_slider_update(h, ~{})
}

_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	sl := (^NS.Object)(h.control)
	if .Value in parts do send(nil, sl, "setValue:", f32(h.slider.value))
	if .Enabled in parts do send(nil, sl, "setEnabled:", NS.BOOL(!h.disabled))
}

// UISlider has no intrinsic width: 160 points, a Column stretches it anyway.
@(private = "file")
slider_size :: proc "c" (self: NS.id, cmd: NS.SEL) -> NS.Size {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(slider_class)}
	size := (proc "c" (^OBJC.objc_super, NS.SEL) -> NS.Size)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd)
	return {max(size.width, 160), size.height}
}

@(private = "file")
slider_moved :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	slider_report(objc_handle(self, Slider_State), sender, false)
}

@(private = "file")
slider_ended :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	slider_report(objc_handle(self, Slider_State), sender, true)
}

// The thumb goes to the snapped value, so a stepped slider moves in steps.
@(private = "file")
slider_report :: proc "c" (h: ^Slider_State, sender: NS.id, end: bool) {
	context = h.ctx
	callback_enter()
	defer callback_exit()
	slider_notify(h, f64(send(f32, (^NS.Object)(sender), "value")), end)
	_slider_update(h, {.Value})
}

// ---- Segmented ----

_segmented_init :: proc(h: ^Segmented_State) {
	cls := objc_class(&segmented_target_class, "NVSegmentedTarget", "NSObject", {{"nvSegment:", auto_cast segmented_picked, "v@:@"}})
	t := objc_own(objc_alloc_with_handle(cls, h))
	items := make([]^NS.Object, len(h.segmented.options), context.temp_allocator)
	for o, i in h.segmented.options do items[i] = ns_string(o)
	c := send(^UI_View, send(^NS.Object, objc_class_object("UISegmentedControl"), "alloc"), "initWithItems:", array_with_objects(raw_data(items), len(items)))
	objc_own(c)
	ui_control_add_target(c, t, intrinsics.objc_find_selector("nvSegment:"), UI_CONTROL_EVENT_VALUE_CHANGED)
	h.root, h.control, h.target = View(c), c, t
	_segmented_update(h, ~{})
}

_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	c := (^NS.Object)(h.control)
	if .Selected in parts do send(nil, c, "setSelectedSegmentIndex:", NS.Integer(h.segmented.selected >= 0 ? h.segmented.selected : int(UI_SEGMENTED_CONTROL_NO_SEGMENT)))
	if .Enabled in parts do send(nil, c, "setEnabled:", NS.BOOL(!h.disabled))
}

@(private = "file")
segmented_picked :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := objc_handle(self, Segmented_State)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	segmented_notify(h, int(send(NS.Integer, (^NS.Object)(sender), "selectedSegmentIndex")))
	_segmented_update(h, {.Selected}) // the app may have set it back
}

// ---- Menu ----

// The shown action sheet. Its actions share one handler, which answers only for this one's: a
// late tap on a closed sheet finds nothing.
@(private = "file") Ios_Menu :: struct {
	h:     ^Menu_State,
	alert: ^NS.Object, // owned
}

@(private = "file") g_ios_menu: ^Ios_Menu

_menu_show :: proc(h: ^Menu_State) {
	if menu_block == nil do menu_block = NS.Block_createGlobalWithParam(nil, menu_action, nv_heap())
	alert := send(^NS.Object, objc_class_object("UIAlertController"), "alertControllerWithTitle:message:preferredStyle:",
		NS.id(nil), NS.id(nil), UI_ALERT_CONTROLLER_STYLE_ACTION_SHEET)
	send(nil, alert, "retain")
	for it in h.menu.items {
		style := it.destructive ? UI_ALERT_ACTION_STYLE_DESTRUCTIVE : UI_ALERT_ACTION_STYLE_DEFAULT
		title := it.checked ? strings.concatenate({"✓ ", it.title}, context.temp_allocator) : it.title // an action sheet has no check mark
		a := send(^NS.Object, objc_class_object("UIAlertAction"), "actionWithTitle:style:handler:", ns_string(title), style, menu_block)
		if it.disabled do send(nil, a, "setEnabled:", NS.BOOL(false))
		send(nil, alert, "addAction:", a)
	}
	cancel := send(^NS.Object, objc_class_object("UIAlertAction"), "actionWithTitle:style:handler:", ns_string("Cancel"), UI_ALERT_ACTION_STYLE_CANCEL, menu_block)
	send(nil, alert, "addAction:", cancel)
	if pop := send(^NS.Object, alert, "popoverPresentationController"); pop != nil { // iPad, iOS 26's iPhone
		r := h.rect
		send(nil, pop, "setSourceView:", (^NS.Object)(h.anchor))
		send(nil, pop, "setSourceRect:", NS.Rect{{NS.Float(r.x), NS.Float(r.y)}, {NS.Float(r.w), NS.Float(r.h)}})
		send(nil, pop, "setBackgroundColor:", ui_color_tertiary_system_background()) // opaque: the glass over a white card left white text unreadable
	}
	m := new(Ios_Menu, nv_heap())
	m.h, m.alert = h, alert
	h.native = m
	g_ios_menu = m
	top := (^NS.Object)(g_app.nav)
	for {
		next := send(^NS.Object, top, "presentedViewController")
		if next == nil do break
		top = next
	}
	send(nil, top, "presentViewController:animated:completion:", alert, NS.BOOL(true), NS.id(nil))
}

_menu_close :: proc(h: ^Menu_State) {
	m := (^Ios_Menu)(h.native)
	if m == nil do return
	h.native = nil
	if presenting := send(^NS.Object, m.alert, "presentingViewController"); presenting != nil && send(^NS.Object, presenting, "presentedViewController") == m.alert {
		send(nil, presenting, "dismissViewControllerAnimated:completion:", NS.BOOL(true), NS.id(nil))
	}
	menu_free_native(m)
}

@(private = "file")
menu_free_native :: proc(m: ^Ios_Menu) {
	if g_ios_menu == m do g_ios_menu = nil
	send(nil, m.alert, "release")
	free(m, nv_heap())
}

// UIKit calls it once the sheet went away; Cancel (also a tap outside) is the last action.
@(private = "file")
menu_action :: proc "c" (_: rawptr, action: NS.id) {
	context = g_app.ctx
	m := g_ios_menu
	if m == nil do return
	i := send(NS.UInteger, send(^NS.Array, m.alert, "actions"), "indexOfObjectIdenticalTo:", action)
	if i >= NS.UInteger(NS.NotFound) do return
	h := m.h
	h.native = nil
	menu_free_native(m)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	menu_notify(h, int(i) < len(h.menu.items) ? int(i) : -1)
}
