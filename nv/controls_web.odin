#+build js
#+private
package nv

// Web stock controls (controls.odin): a <label> around an <input type=checkbox> (nv.css draws a
// Material switch for the Switch kind) or an <input type=radio> without a name (no group), <select>, <input type=range>, a radiogroup of buttons styled
// like Material's SegmentedButton, and a DOM menu over #nv-app (nv.js). Their events come back
// through nv_web_event.

import "core:fmt"

@(private = "file")
web_ctl :: #force_inline proc "contextless" (p: rawptr) -> Web_Id {
	return Web_Id(uintptr(p))
}

// ---- Toggle ----

// The label's text at the start and the switch at the end (a settings row); a checkbox or a radio
// before it.
_toggle_init :: proc(h: ^Toggle_State) {
	t := h.toggle
	root := web_create("label", t.kind == .Switch ? "nv-toggle nv-switch" : "nv-toggle nv-check")
	box := web_create("input")
	js_attr(box, "type", t.kind == .Radio ? "radio" : "checkbox")
	if t.kind == .Switch do js_attr(box, "role", "switch")
	web_style_text(root, t.style)
	text: Web_Id
	if t.label != "" {
		text = web_create("span")
		js_text(text, t.label)
	}
	if text != 0 && t.kind == .Switch do js_append(root, text)
	js_append(root, box)
	if text != 0 && t.kind != .Switch do js_append(root, text)
	js_listen(box, .Toggle, h, 0)
	h.root = web_view(root)
	h.control = rawptr(uintptr(box))
	_toggle_update(h, ~{})
}

_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	box := web_ctl(h.control)
	if .On in parts do js_prop_set(box, "checked", h.toggle.on ? 1 : 0)
	if .Enabled in parts do js_disabled(box, b32(h.disabled))
}

web_toggle_changed :: proc(h: ^Toggle_State, on: bool) {
	toggle_notify(h, on)
	_toggle_update(h, {.On}) // the app may have set it back
}

// ---- Select ----

_select_init :: proc(h: ^Select_State) {
	sel := web_create("select", "nv-select")
	web_style_text(sel, h.select.style)
	js_listen(sel, .Select, h, 0)
	h.root = web_view(sel)
	h.control = rawptr(uintptr(sel))
	_select_update(h, ~{})
}

_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	sel := web_ctl(h.control)
	if .Options in parts {
		js_clear(sel)
		for o in h.select.options do js_option_add(sel, o)
	}
	if .Options in parts || .Selected in parts do js_prop_set(sel, "selectedIndex", f64(h.select.selected))
	if .Enabled in parts do js_disabled(sel, b32(h.disabled))
}

// ---- Slider ----

// `input` while dragging (end false), `change` once let go or for a key (end true).
_slider_init :: proc(h: ^Slider_State) {
	s := h.slider
	r := web_create("input", "nv-slider")
	js_attr(r, "type", "range")
	js_attr(r, "min", fmt.tprint(s.min))
	js_attr(r, "max", fmt.tprint(s.max))
	js_attr(r, "step", s.step > 0 ? fmt.tprint(s.step) : "any")
	js_listen(r, .Slider, h, 0)
	h.root = web_view(r)
	h.control = rawptr(uintptr(r))
	_slider_update(h, ~{})
}

_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	r := web_ctl(h.control)
	if .Value in parts do js_prop_set(r, "valueAsNumber", h.slider.value)
	if .Enabled in parts do js_disabled(r, b32(h.disabled))
}

web_slider_moved :: proc(h: ^Slider_State, end: bool) {
	slider_notify(h, js_prop_get(web_ctl(h.control), "valueAsNumber"), end)
}

// ---- Segmented ----

_segmented_init :: proc(h: ^Segmented_State) {
	g := web_create("div", "nv-segmented")
	js_attr(g, "role", "radiogroup")
	for o in h.segmented.options do js_option_add(g, o)
	js_listen(g, .Segment, h, 0)
	h.root = web_view(g)
	h.control = rawptr(uintptr(g))
	_segmented_update(h, ~{})
}

_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	g := web_ctl(h.control)
	if .Selected in parts do js_segment_select(g, i32(h.segmented.selected))
	if .Enabled in parts do js_disabled(g, b32(h.disabled))
}

web_segment_clicked :: proc(h: ^Segmented_State, index: int) {
	segmented_notify(h, index)
	_segmented_update(h, {.Selected}) // the segments only change here
}

// ---- Menu ----

// nv.js answers from a later task (Web_Event.Menu_Pick, -1 when dismissed) and releases the menu's
// element first; after js_menu_close it answers nothing.
_menu_show :: proc(h: ^Menu_State) {
	m := js_menu_create(h)
	for it in h.menu.items do js_menu_item(m, it.title, i32(it.icon), b32(it.destructive), b32(it.disabled), b32(it.checked))
	h.native = rawptr(uintptr(m))
	r := h.rect
	js_menu_open(m, web_id(h.anchor), r.x, r.y, r.w, r.h)
}

_menu_close :: proc(h: ^Menu_State) {
	if h.native == nil do return
	js_menu_close(web_ctl(h.native))
	h.native = nil
}

web_menu_picked :: proc(h: ^Menu_State, index: int) {
	h.native = nil // released by nv.js
	menu_notify(h, index)
}
