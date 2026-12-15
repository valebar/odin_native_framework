#+build darwin:default
#+private
package nv

// macOS stock controls (controls.odin): NSSwitch (beside a label in an NSStackView) or an NSButton
// checkbox, NSPopUpButton, NSSlider, NSSegmentedControl, and an NSMenu popped up at its anchor.
// Each action goes to an NVControlTarget holding the handle.

import "base:intrinsics"
import "base:runtime"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private = "file") toggle_target_class, radio_holder_class, select_target_class, slider_target_class, segmented_target_class, menu_target_class, slider_class: NS.Class

@(private = "file")
control_font :: proc(control: ^NS.Object, s: Text_Style) {
	if style_sets_font(s) do send(nil, control, "setFont:", apple_font(s, font_point_size(send(^NS.Object, control, "font")), false))
}

// ---- Toggle ----

_toggle_init :: proc(h: ^Toggle_State) {
	cls := objc_class(&toggle_target_class, "NVToggleTarget", "NSObject", {{"nvToggle:", auto_cast toggle_clicked, "v@:@"}})
	t := objc_own(objc_alloc_with_handle(cls, h))
	action := intrinsics.objc_find_selector("nvToggle:")
	t_ := h.toggle
	control: ^NS.Object
	if t_.kind != .Switch {
		if t_.kind == .Radio do control = send(^NS.Object, objc_class_object("NSButton"), "radioButtonWithTitle:target:action:", ns_string(t_.label), t, action)
		else do control = send(^NS.Object, objc_class_object("NSButton"), "checkboxWithTitle:target:action:", ns_string(t_.label), t, action)
		control_font(control, t_.style)
		if t_.style.color.a > 0 {
			attrs := send(^NS.Object, objc_class_object("NSDictionary"), "dictionaryWithObject:forKey:", canvas_color(t_.style.color), ns_string("NSColor"))
			title := send(^NS.Object, send(^NS.Object, objc_class_object("NSAttributedString"), "alloc"), "initWithString:attributes:", ns_string(t_.label), attrs)
			send(nil, control, "setAttributedTitle:", title)
			send(nil, title, "release")
		}
		objc_own(control)->retain()
		h.root = View(control)
		if t_.kind == .Radio { // AppKit groups radios that share a superview and an action: one each
			hcls := objc_class(&radio_holder_class, "NVRadioHolder", "NSView", {{"intrinsicContentSize", auto_cast radio_holder_size, "{CGSize=dd}@:"}})
			holder := objc_own(send(^NS.Object, send(^NS.Object, (^NS.Object)(rawptr(hcls)), "alloc"), "initWithFrame:", NS.Rect{}))
			send(nil, control, "setFrame:", NS.Rect{}) // else autoresizing adds the holder's size to its fitted one
			send(nil, control, "setAutoresizingMask:", NS.UInteger(2 | 16)) // width and height sizable
			send(nil, holder, "addSubview:", control)
			h.root = View(holder)
		}
	} else {
		control = send(^NS.Object, send(^NS.Object, objc_class_object("NSSwitch"), "alloc"), "init")
		objc_own(control)
		send(nil, control, "setTarget:", t)
		send(nil, control, "setAction:", action)
		if t_.label == "" {
			h.root = View(control)
		} else { // the label at the start, the switch at the end: a stretched toggle is a settings row
			label := text_field_label(ns_string(t_.label))
			control_font(label, t_.style)
			if t_.style.color.a > 0 do send(nil, label, "setTextColor:", canvas_color(t_.style.color))
			stack := send(^NS.Object, send(^NS.Object, objc_class_object("NSStackView"), "alloc"), "init")
			objc_own(stack)
			send(nil, stack, "setSpacing:", NS.Float(12))
			send(nil, stack, "setAlignment:", NS.Integer(10)) // NSLayoutAttributeCenterY
			send(nil, stack, "addView:inGravity:", label, NS.Integer(1)) // leading
			send(nil, stack, "addView:inGravity:", control, NS.Integer(3)) // trailing
			h.root = View(stack)
		}
	}
	h.control = control
	h.target = t
	_toggle_update(h, ~{})
}

_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	c := (^NS.Object)(h.control)
	if .On in parts do send(nil, c, "setState:", NS.Integer(h.toggle.on ? 1 : 0))
	if .Enabled in parts do send(nil, c, "setEnabled:", NS.BOOL(!h.disabled))
}

@(private = "file")
toggle_clicked :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := objc_handle(self, Toggle_State)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	toggle_notify(h, send(NS.Integer, (^NS.Object)(sender), "state") != 0)
	_toggle_update(h, {.On}) // the app may have set it back
}

@(private = "file")
radio_holder_size :: proc "c" (self: NS.id, _: NS.SEL) -> NS.Size {
	sub := send(^NS.Array, (^NS.Object)(self), "subviews")
	return send(NS.Size, send(^NS.Object, sub, "objectAtIndex:", NS.UInteger(0)), "intrinsicContentSize")
}

// ---- Select ----

_select_init :: proc(h: ^Select_State) {
	cls := objc_class(&select_target_class, "NVSelectTarget", "NSObject", {{"nvSelect:", auto_cast select_picked, "v@:@"}})
	t := objc_own(objc_alloc_with_handle(cls, h))
	p := send(^NS.Object, send(^NS.Object, objc_class_object("NSPopUpButton"), "alloc"), "initWithFrame:pullsDown:", NS.Rect{}, NS.BOOL(false))
	objc_own(p)
	send(nil, p, "setTarget:", t)
	send(nil, p, "setAction:", intrinsics.objc_find_selector("nvSelect:"))
	control_font(p, h.select.style)
	h.root, h.control, h.target = View(p), p, t
	_select_update(h, ~{})
}

_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	p := (^NS.Object)(h.control)
	if .Options in parts {
		send(nil, p, "removeAllItems")
		for o in h.select.options {
			send(nil, p, "addItemWithTitle:", ns_string("")) // addItemWithTitle: drops a repeated title
			send(nil, send(^NS.Object, p, "lastItem"), "setTitle:", ns_string(o))
		}
	}
	if .Selected in parts || .Options in parts do send(nil, p, "selectItemAtIndex:", NS.Integer(h.select.selected))
	if .Enabled in parts do send(nil, p, "setEnabled:", NS.BOOL(!h.disabled))
}

@(private = "file")
select_picked :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := objc_handle(self, Select_State)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	select_pick_notify(h, int(send(NS.Integer, (^NS.Object)(sender), "indexOfSelectedItem"))) // the current item's too
}

// ---- Slider ----

_slider_init :: proc(h: ^Slider_State) {
	cls := objc_class(&slider_target_class, "NVSliderTarget", "NSObject", {{"nvSlide:", auto_cast slider_moved, "v@:@"}})
	t := objc_own(objc_alloc_with_handle(cls, h))
	scls := objc_class(&slider_class, "NVSlider", "NSSlider", {{"intrinsicContentSize", auto_cast slider_size, "{CGSize=dd}@:"}})
	s := h.slider
	sl := send(^NS.Object, (^NS.Object)(rawptr(scls)), "sliderWithValue:minValue:maxValue:target:action:",
		NS.Float(s.value), NS.Float(s.min), NS.Float(s.max), t, intrinsics.objc_find_selector("nvSlide:"))
	objc_own(sl)->retain()
	send(nil, sl, "setContinuous:", NS.BOOL(true))
	if s.step > 0 && (s.max - s.min) / s.step <= 10 {
		send(nil, sl, "setNumberOfTickMarks:", NS.Integer(int((s.max - s.min) / s.step + 0.5) + 1))
		send(nil, sl, "setAllowsTickMarkValuesOnly:", NS.BOOL(true))
	}
	h.root, h.control, h.target = View(sl), sl, t
	_slider_update(h, ~{})
}

_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	sl := (^NS.Object)(h.control)
	if .Value in parts do send(nil, sl, "setDoubleValue:", h.slider.value)
	if .Enabled in parts do send(nil, sl, "setEnabled:", NS.BOOL(!h.disabled))
}

// NSSlider has no intrinsic width: 160 points, a Column stretches it anyway.
@(private = "file")
slider_size :: proc "c" (self: NS.id, cmd: NS.SEL) -> NS.Size {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(slider_class)}
	size := (proc "c" (^OBJC.objc_super, NS.SEL) -> NS.Size)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd)
	return {max(size.width, 160), size.height}
}

@(private = "file")
slider_moved :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := objc_handle(self, Slider_State)
	context = h.ctx
	ev := send(^NS.Object, objc_class_object("NSApplication"), "sharedApplication")
	ev = send(^NS.Object, ev, "currentEvent")
	kind := ev != nil ? send(NS.UInteger, ev, "type") : 0
	end := kind != 1 && kind != 6 // not LeftMouseDown / LeftMouseDragged: the mouse went up, or a key
	callback_enter()
	defer callback_exit()
	slider_notify(h, f64(send(NS.Float, (^NS.Object)(sender), "doubleValue")), end)
}

// ---- Segmented ----

_segmented_init :: proc(h: ^Segmented_State) {
	cls := objc_class(&segmented_target_class, "NVSegmentedTarget", "NSObject", {{"nvSegment:", auto_cast segmented_picked, "v@:@"}})
	t := objc_own(objc_alloc_with_handle(cls, h))
	c := send(^NS.Object, send(^NS.Object, objc_class_object("NSSegmentedControl"), "alloc"), "init")
	objc_own(c)
	send(nil, c, "setSegmentCount:", NS.Integer(len(h.segmented.options)))
	for o, i in h.segmented.options do send(nil, c, "setLabel:forSegment:", ns_string(o), NS.Integer(i))
	send(nil, c, "setTrackingMode:", NS.Integer(0)) // NSSegmentSwitchTrackingSelectOne
	send(nil, c, "setTarget:", t)
	send(nil, c, "setAction:", intrinsics.objc_find_selector("nvSegment:"))
	h.root, h.control, h.target = View(c), c, t
	_segmented_update(h, ~{})
}

_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	c := (^NS.Object)(h.control)
	if .Selected in parts do send(nil, c, "setSelectedSegment:", NS.Integer(h.segmented.selected))
	if .Enabled in parts do send(nil, c, "setEnabled:", NS.BOOL(!h.disabled))
}

@(private = "file")
segmented_picked :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := objc_handle(self, Segmented_State)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	segmented_notify(h, int(send(NS.Integer, (^NS.Object)(sender), "selectedSegment")))
	_segmented_update(h, {.Selected}) // a pick of the selected one, or the app set it back
}

// ---- Menu ----

// The native side of a shown menu. It outlives the Menu_State when the core closes the menu
// while its popup is queued or tracking: `closed` then keeps the state from being touched.
@(private = "file") Mac_Menu :: struct {
	h:      ^Menu_State,
	menu:   ^NS.Object, // owned
	target: NS.id,      // owned
	picked: int,
	closed: bool,
	ctx:    runtime.Context,
}

_menu_show :: proc(h: ^Menu_State) {
	cls := objc_class(&menu_target_class, "NVMenuTarget", "NSObject", {
		{"nvPick:", auto_cast menu_picked, "v@:@"},
		{"nvPopUp:", auto_cast menu_pop_up, "v@:@"},
	})
	m := new(Mac_Menu, nv_heap())
	m.h, m.picked, m.ctx = h, -1, context
	m.target = objc_alloc_with_handle(cls, m)
	m.menu = send(^NS.Object, send(^NS.Object, objc_class_object("NSMenu"), "alloc"), "initWithTitle:", ns_string(""))
	send(nil, m.menu, "setAutoenablesItems:", NS.BOOL(false))
	size := font_point_size(send(^NS.Object, m.menu, "font"))
	for it, i in h.menu.items {
		item := send(^NS.Object, send(^NS.Object, objc_class_object("NSMenuItem"), "alloc"), "initWithTitle:action:keyEquivalent:",
			ns_string(it.title), intrinsics.objc_find_selector("nvPick:"), ns_string(""))
		send(nil, item, "setTarget:", m.target)
		send(nil, item, "setTag:", NS.Integer(i))
		send(nil, item, "setEnabled:", NS.BOOL(!it.disabled))
		if it.checked do send(nil, item, "setState:", NS.Integer(1)) // NSControlStateValueOn
		if img := menu_symbol(it.icon, size); img != nil do send(nil, item, "setImage:", img)
		if it.destructive {
			red := send(^NS.Object, objc_class_object("NSColor"), "systemRedColor")
			attrs := send(^NS.Object, objc_class_object("NSDictionary"), "dictionaryWithObject:forKey:", red, ns_string("NSColor"))
			title := send(^NS.Object, send(^NS.Object, objc_class_object("NSAttributedString"), "alloc"), "initWithString:attributes:", ns_string(it.title), attrs)
			send(nil, item, "setAttributedTitle:", title)
			send(nil, title, "release")
		}
		send(nil, m.menu, "addItem:", item)
		send(nil, item, "release")
	}
	h.native = m
	// The popup runs its own loop: start it on the next turn, so menu_show returns first.
	send(nil, (^NS.Object)(m.target), "performSelector:withObject:afterDelay:", intrinsics.objc_find_selector("nvPopUp:"), NS.id(nil), NS.Float(0))
}

_menu_close :: proc(h: ^Menu_State) {
	m := (^Mac_Menu)(h.native)
	if m == nil do return
	m.closed = true
	m.h = nil
	send(nil, m.menu, "cancelTrackingWithoutAnimation") // when tracking; nvPopUp then returns and frees m
}

@(private = "file")
menu_symbol :: proc(icon: Icon, size: f64) -> ^NS.Object {
	name := sf_symbol_names[icon]
	if name == "" do return nil
	img := send(^NS.Object, objc_class_object("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", ns_string(name), (^NS.String)(nil))
	if img == nil do return nil
	cfg := send(^NS.Object, objc_class_object("NSImageSymbolConfiguration"), "configurationWithPointSize:weight:", NS.Float(size), NS.Float(0))
	return send(^NS.Object, img, "imageWithSymbolConfiguration:", cfg)
}

@(private = "file")
menu_picked :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	m := objc_handle(self, Mac_Menu)
	m.picked = int(send(NS.Integer, (^NS.Object)(sender), "tag"))
}

@(private = "file")
menu_pop_up :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	m := objc_handle(self, Mac_Menu)
	context = m.ctx
	if !m.closed {
		h := m.h
		anchor := (^NS.Object)(h.anchor)
		r := h.rect
		if r.w <= 0 && r.h <= 0 { // shown before the first layout: the whole anchor
			b := send(NS.Rect, anchor, "bounds")
			r = {0, 0, f64(b.size.width), f64(b.size.height)}
		}
		y := r.y + r.h
		if !send(bool, anchor, "isFlipped") do y = f64(send(NS.Rect, anchor, "bounds").size.height) - y
		send(NS.BOOL, m.menu, "popUpMenuPositioningItem:atLocation:inView:", NS.id(nil), NS.Point{NS.Float(r.x), NS.Float(y)}, anchor)
	}
	if !m.closed {
		m.closed = true
		callback_enter()
		menu_notify(m.h, m.picked)
		callback_exit()
	}
	send(nil, m.menu, "release")
	send(nil, (^NS.Object)(m.target), "release")
	free(m, nv_heap())
}
