package nv

// The stock controls: Toggle (a switch, a checkbox or a radio), Select (a dropdown), Slider, Segmented, and
// the popup menu (menu_show). Each is the platform's own control; the shape is every widget's:
// `x_create`, `view(h)`, setters that never call the app back, and callbacks that get `user` first.

import "base:runtime"
import "core:strings"

// ---- Toggle ----

Toggle_Kind :: enum u8 { Switch, Checkbox, Radio }

// An on / off control with an optional label beside it (iOS has no checkbox: a switch there). A
// radio stands alone: the user only turns it on, and the app turns the rest of its group off.
Toggle :: struct {
	kind:      Toggle_Kind,
	on:        bool,
	label:     string, // copied; "" for none
	on_change: proc(user: rawptr, on: bool), // optional; when the user flips it
	user:      rawptr,
	style:     Text_Style, // the label's, over the theme's body style
}

Toggle_Handle :: Handle(Toggle_State)

@(private) Toggle_State :: struct {
	slot: Slot_Id,
	toggle:   Toggle, // toggle.label is an owned copy; toggle.on is current
	scope:    ^Scope,
	ctx:      runtime.Context,
	root:     View,   // embedded by the app
	control:  rawptr, // NSSwitch* or NSButton* / UISwitch* or NVRadioRow* / Switch, CheckBox or RadioButton / GtkSwitch* or GtkCheckButton* / Button HWND / <input>
	target:   rawptr, // target / listener object, where the platform needs one
	disabled: bool,
}

// What _toggle_update re-applies from h.toggle (and h.disabled).
@(private) Toggle_Part :: enum u8 {On, Enabled}
@(private) Toggle_Parts :: bit_set[Toggle_Part; u8]

toggle_create :: proc(t: Toggle, loc := #caller_location) -> Toggle_Handle {
	h := handle_new(Toggle_State, loc)
	h.toggle = t
	h.toggle.label = strings.clone(t.label, nv_heap())
	h.toggle.style = text_style_unspaced(text_style_merge(t.style, g_theme.body))
	h.ctx = context
	font_retain(h.toggle.style.font)
	scope_on_dispose(toggle_dispose, h)
	g_backend.toggle_init(h)
	node_new_measured(h.root)
	auto_register(.Toggle, h, h.root, View(h.control))
	return handle_of(h)
}

@(private)
toggle_dispose :: proc(data: rawptr) {
	h := (^Toggle_State)(data)
	delete(h.toggle.label, nv_heap())
	font_free(h.toggle.style.font)
}

@(private)
toggle_view :: proc(handle: Toggle_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

toggle_is_on :: proc(handle: Toggle_Handle, loc := #caller_location) -> bool {
	h, ok := handle_get(handle, "toggle_is_on", loc)
	return ok && h.toggle.on
}

// Sets the state without calling `on_change`.
toggle_set_on :: proc(handle: Toggle_Handle, on: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "toggle_set_on", loc)
	if !ok || h.toggle.on == on do return
	h.toggle.on = on
	g_backend.toggle_update(h, {.On})
}

toggle_set_enabled :: proc(handle: Toggle_Handle, enabled: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "toggle_set_enabled", loc)
	if !ok || h.disabled == !enabled do return
	h.disabled = !enabled
	g_backend.toggle_update(h, {.Enabled})
}

// Called by the backends when the user flipped it to `on` (a radio's off is dropped: the backend
// then sets it back).
@(private)
toggle_notify :: proc(h: ^Toggle_State, on: bool) {
	if h.toggle.on == on || (h.toggle.kind == .Radio && !on) do return
	h.toggle.on = on
	if h.disabled || h.toggle.on_change == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_change")
	h.toggle.on_change(h.toggle.user, on)
}

// ---- Select ----

// A dropdown of `options`: NSPopUpButton, a UIButton with a menu, Spinner, GtkDropDown
// (GTK 3: GtkComboBoxText), a drop-down ComboBox, <select>.
Select :: struct {
	options:   []string, // copied
	selected:  int,      // -1 for none
	on_change: proc(user: rawptr, index: int), // optional; when the user picks another option
	// Optional; every pick by the user, the current option's too, after `on_change` (Flutter's
	// DropdownButton.onChanged). The web's <select> reports only a change.
	on_pick:   proc(user: rawptr, index: int),
	user:      rawptr,
	style:     Text_Style, // over the theme's body style
}

Select_Handle :: Handle(Select_State)

@(private) Select_State :: struct {
	slot: Slot_Id,
	select:   Select, // select.options is an owned copy; select.selected is current
	scope:    ^Scope,
	ctx:      runtime.Context,
	root:     View,
	control:  rawptr, // NSPopUpButton* / UIButton* / Spinner / GtkDropDown* or GtkComboBoxText* / ComboBox HWND / <select>
	target:   rawptr,
	disabled: bool,
	silent:   bool,   // set while the core changes it: the backend's change events say nothing
}

// What _select_update re-applies from h.select (and h.disabled).
@(private) Select_Part :: enum u8 {Options, Selected, Enabled}
@(private) Select_Parts :: bit_set[Select_Part; u8]

select_create :: proc(s: Select, loc := #caller_location) -> Select_Handle {
	h := handle_new(Select_State, loc)
	h.select = s
	h.select.options = strings_clone(s.options)
	h.select.selected = s.selected >= 0 && s.selected < len(s.options) ? s.selected : -1
	h.select.style = text_style_unspaced(text_style_merge(s.style, g_theme.body))
	h.ctx = context
	font_retain(h.select.style.font)
	scope_on_dispose(select_dispose, h)
	h.silent = true
	g_backend.select_init(h)
	h.silent = false
	node_new_measured(h.root)
	auto_register(.Select, h, h.root, View(h.control))
	return handle_of(h)
}

@(private)
select_dispose :: proc(data: rawptr) {
	h := (^Select_State)(data)
	strings_delete(h.select.options)
	font_free(h.select.style.font)
}

@(private)
select_view :: proc(handle: Select_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

select_selected :: proc(handle: Select_Handle, loc := #caller_location) -> int {
	h, ok := handle_get(handle, "select_selected", loc)
	return ok ? h.select.selected : -1
}

// Selects option `index` (-1 for none) without calling `on_change`.
select_set_selected :: proc(handle: Select_Handle, index: int, loc := #caller_location) {
	h, ok := handle_get(handle, "select_set_selected", loc)
	if !ok do return
	i := index >= 0 && index < len(h.select.options) ? index : -1
	if h.select.selected == i do return
	h.select.selected = i
	h.silent = true
	g_backend.select_update(h, {.Selected})
	h.silent = false
}

// Replaces the options (copied) and the selection, without calling `on_change`.
select_set_options :: proc(handle: Select_Handle, options: []string, selected: int, loc := #caller_location) {
	h, ok := handle_get(handle, "select_set_options", loc)
	if !ok do return
	old := h.select.options
	h.select.options = strings_clone(options)
	strings_delete(old)
	h.select.selected = selected >= 0 && selected < len(options) ? selected : -1
	h.silent = true
	g_backend.select_update(h, {.Options, .Selected})
	h.silent = false
	node_remeasure(h.root)
}

select_set_enabled :: proc(handle: Select_Handle, enabled: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "select_set_enabled", loc)
	if !ok || h.disabled == !enabled do return
	h.disabled = !enabled
	g_backend.select_update(h, {.Enabled})
}

// Called by the backends when the user picked option `index`, the current one too: `on_change`
// for another option, then `on_pick`. For a platform event that also follows a set, select_notify.
// `changed`: the backend's change event, which comes first there, already ran select_notify.
@(private)
select_pick_notify :: proc(h: ^Select_State, index: int, changed := false) {
	if h.silent || index < 0 || index >= len(h.select.options) do return
	callback_enter() // keeps h's scope if on_change retires it
	defer callback_exit()
	if !changed do select_notify(h, index)
	if h.disabled || h.select.on_pick == nil || !scope_live(h.scope) do return
	callback_in(h.slot, "on_pick")
	h.select.on_pick(h.select.user, index)
}

// Called by the backends when the selection became `index`: `on_change` if it is another option.
@(private)
select_notify :: proc(h: ^Select_State, index: int) {
	if h.silent || index < 0 || index >= len(h.select.options) || h.select.selected == index do return
	h.select.selected = index
	if h.disabled || h.select.on_change == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_change")
	h.select.on_change(h.select.user, index)
}

// ---- Slider ----

// A value between `min` and `max`, in `step`s when step > 0: NSSlider, UISlider, SeekBar,
// GtkScale, a trackbar, <input type=range>.
Slider :: struct {
	min, max:  f64, // max <= min counts as min + 1
	value:     f64,
	step:      f64, // 0: continuous
	on_change: proc(user: rawptr, value: f64), // optional; while the user drags
	on_end:    proc(user: rawptr, value: f64), // optional; once the user lets go
	user:      rawptr,
}

Slider_Handle :: Handle(Slider_State)

@(private) Slider_State :: struct {
	slot: Slot_Id,
	slider:   Slider, // slider.value is current
	scope:    ^Scope,
	ctx:      runtime.Context,
	root:     View,
	control:  rawptr, // NSSlider* / UISlider* / SeekBar / GtkScale* / trackbar HWND / <input>
	target:   rawptr,
	disabled: bool,
	silent:   bool,
}

// What _slider_update re-applies from h.slider (and h.disabled).
@(private) Slider_Part :: enum u8 {Value, Enabled}
@(private) Slider_Parts :: bit_set[Slider_Part; u8]

slider_create :: proc(s: Slider, loc := #caller_location) -> Slider_Handle {
	h := handle_new(Slider_State, loc)
	h.slider = s
	if h.slider.max <= h.slider.min do h.slider.max = h.slider.min + 1
	h.slider.value = slider_snap(&h.slider, s.value)
	h.ctx = context
	h.silent = true
	g_backend.slider_init(h)
	h.silent = false
	node_new_measured(h.root)
	auto_register(.Slider, h, h.root, View(h.control))
	return handle_of(h)
}

@(private)
slider_view :: proc(handle: Slider_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

slider_value :: proc(handle: Slider_Handle, loc := #caller_location) -> f64 {
	h, ok := handle_get(handle, "slider_value", loc)
	return ok ? h.slider.value : 0
}

// Sets the value (clamped, on a step) without calling the app.
slider_set_value :: proc(handle: Slider_Handle, value: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "slider_set_value", loc)
	if !ok do return
	v := slider_snap(&h.slider, value)
	if h.slider.value == v do return
	h.slider.value = v
	h.silent = true
	g_backend.slider_update(h, {.Value})
	h.silent = false
}

slider_set_enabled :: proc(handle: Slider_Handle, enabled: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "slider_set_enabled", loc)
	if !ok || h.disabled == !enabled do return
	h.disabled = !enabled
	g_backend.slider_update(h, {.Enabled})
}

// `v` clamped to the range and on the nearest step.
@(private)
slider_snap :: proc "contextless" (s: ^Slider, value: f64) -> f64 {
	v := clamp(value, s.min, s.max)
	if s.step > 0 {
		n := f64(i64((v - s.min) / s.step + 0.5))
		v = min(s.min + n * s.step, s.max)
	}
	return v
}

// Called by the backends while the user drags (end false) and once as they let go (end true).
// The value is snapped here, so a backend may report its raw position.
@(private)
slider_notify :: proc(h: ^Slider_State, value: f64, end: bool) {
	if h.silent do return
	v := slider_snap(&h.slider, value)
	changed := v != h.slider.value
	h.slider.value = v
	if h.disabled || !scope_live(h.scope) do return
	cb := end ? h.slider.on_end : h.slider.on_change
	if !end && !changed do return
	if end && changed && h.slider.on_change != nil { // a jump without a drag (a tap, a key): on_change first
		callback_enter()
		callback_in(h.slot, "on_change")
		h.slider.on_change(h.slider.user, v)
		callback_exit()
	}
	if cb == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, end ? "on_end" : "on_change")
	cb(h.slider.user, v)
}

// ---- Segmented ----

// A row of mutually exclusive segments: NSSegmentedControl, UISegmentedControl; elsewhere built
// from toggle buttons.
Segmented :: struct {
	options:   []string, // copied
	selected:  int,      // -1 for none
	on_change: proc(user: rawptr, index: int), // optional; when the user picks another segment
	user:      rawptr,
}

Segmented_Handle :: Handle(Segmented_State)

@(private) Segmented_State :: struct {
	slot: Slot_Id,
	segmented: Segmented, // options owned, selected current
	scope:     ^Scope,
	ctx:       runtime.Context,
	root:      View,
	control:   rawptr,
	target:    rawptr,
	disabled:  bool,
	silent:    bool,
	cells:     [dynamic]rawptr, // the segments, where they are views of their own (nv_heap)
}

// What _segmented_update re-applies from h.segmented (and h.disabled).
@(private) Segmented_Part :: enum u8 {Selected, Enabled}
@(private) Segmented_Parts :: bit_set[Segmented_Part; u8]

segmented_create :: proc(s: Segmented, loc := #caller_location) -> Segmented_Handle {
	h := handle_new(Segmented_State, loc)
	h.segmented = s
	h.segmented.options = strings_clone(s.options)
	h.segmented.selected = s.selected >= 0 && s.selected < len(s.options) ? s.selected : -1
	h.ctx = context
	h.cells.allocator = nv_heap()
	scope_on_dispose(segmented_dispose, h)
	h.silent = true
	g_backend.segmented_init(h)
	h.silent = false
	node_new_measured(h.root)
	auto_register(.Segmented, h, h.root, View(h.control))
	return handle_of(h)
}

@(private)
segmented_dispose :: proc(data: rawptr) {
	h := (^Segmented_State)(data)
	strings_delete(h.segmented.options)
	delete(h.cells)
}

@(private)
segmented_view :: proc(handle: Segmented_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

segmented_selected :: proc(handle: Segmented_Handle, loc := #caller_location) -> int {
	h, ok := handle_get(handle, "segmented_selected", loc)
	return ok ? h.segmented.selected : -1
}

// Selects segment `index` (-1 for none) without calling `on_change`.
segmented_set_selected :: proc(handle: Segmented_Handle, index: int, loc := #caller_location) {
	h, ok := handle_get(handle, "segmented_set_selected", loc)
	if !ok do return
	i := index >= 0 && index < len(h.segmented.options) ? index : -1
	if h.segmented.selected == i do return
	h.segmented.selected = i
	h.silent = true
	g_backend.segmented_update(h, {.Selected})
	h.silent = false
}

segmented_set_enabled :: proc(handle: Segmented_Handle, enabled: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "segmented_set_enabled", loc)
	if !ok || h.disabled == !enabled do return
	h.disabled = !enabled
	g_backend.segmented_update(h, {.Enabled})
}

// Called by the backends when the user picked segment `index`.
@(private)
segmented_notify :: proc(h: ^Segmented_State, index: int) {
	if h.silent || index < 0 || index >= len(h.segmented.options) || h.segmented.selected == index do return
	h.segmented.selected = index
	if h.disabled || h.segmented.on_change == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_change")
	h.segmented.on_change(h.segmented.user, index)
}

// ---- Popup menu ----

Menu_Item :: struct {
	title:       string, // copied
	icon:        Icon,   // where the platform shows menu icons; Windows shows .Done as its check mark
	destructive: bool,   // red where the platform has a destructive style
	disabled:    bool,
	checked:     bool,   // a check mark: NSMenuItem's on state, a checkable Android item, MF_CHECKED, a ✓ elsewhere
}

// A popup menu: NSMenu, UIAlertController's action sheet (iOS can't open a UIMenu from code),
// PopupMenu, GtkPopoverMenu (GTK 3: GtkMenu), TrackPopupMenuEx, a DOM menu. At most one is shown;
// it belongs to the top page and closes, calling nothing, when that page pops.
Menu :: struct {
	items:     []Menu_Item, // copied
	on_select: proc(user: rawptr, index: int), // optional; a dismissal calls nothing
	user:      rawptr,
}

Menu_Handle :: Handle(Menu_State)

@(private) Menu_State :: struct {
	slot: Slot_Id,
	menu:   Menu, // items owned
	ctx:    runtime.Context,
	page:   ^Page_State,
	anchor: View, // the widget it points at
	scope:  ^Scope, // the anchor's: a dialog's closing takes the menu down
	rect:   Rect, // in the anchor's space
	native: rawptr,
	target: rawptr,
}

@(private) g_menu: ^Menu_State // the shown one

// Shows a menu at `anchor` (any widget handle), pointing at `rect` inside it (the anchor's points:
// a canvas area such as a ⋮ button), or at the whole widget when rect is zero (h.rect is then the
// anchor's laid-out size, still empty before the first layout: backends then take its bounds). A shown menu is
// closed first, calling nothing. Returns a handle for menu_close.
menu_show :: proc(m: Menu, anchor: Handle($T), rect: [4]f64 = {}, loc := #caller_location) -> Menu_Handle {
	v := view_of(anchor, "menu_show", loc)
	if v == nil || len(g_nav) == 0 do return {}
	h := menu_present(m, v, rect, loc)
	if g_menu != nil do g_menu.scope = g_slots[anchor.index].scope
	return h
}

@(private)
menu_present :: proc(m: Menu, v: View, rect: [4]f64, loc: runtime.Source_Code_Location) -> Menu_Handle {
	if g_menu != nil do menu_dismiss(g_menu)
	tip_hide_all()
	h := new(Menu_State)
	h.menu = m
	h.slot = handle_make(h, Menu_State, loc)
	h.menu.items = make([]Menu_Item, len(m.items))
	for it, i in m.items {
		h.menu.items[i] = it
		h.menu.items[i].title = strings.clone(it.title)
	}
	h.ctx = context
	h.page = g_nav[len(g_nav) - 1]
	h.anchor = v
	h.rect = {rect[0], rect[1], rect[2], rect[3]}
	if rect == {} {
		if n := g_nodes[v]; n != nil do h.rect = {0, 0, n.rect.w, n.rect.h}
	}
	g_menu = h
	handle := handle_of(h) // a backend may answer at once (menu_notify frees h)
	g_backend.menu_show(h)
	return handle
}

// Closes the menu, calling nothing.
menu_close :: proc(handle: Menu_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "menu_close", loc)
	if !ok || g_menu != h do return // already answering: menu_notify frees it
	menu_dismiss(h)
}

// The shown menu, if any (for the tester and the backends).
@(private)
menu_shown :: proc "contextless" () -> ^Menu_State {
	return g_menu
}

@(private)
menu_dismiss :: proc(h: ^Menu_State) {
	if g_menu == h do g_menu = nil
	g_backend.menu_close(h)
	menu_free(h)
}

@(private)
menu_free :: proc(h: ^Menu_State) {
	for it in h.menu.items do delete(it.title)
	delete(h.menu.items)
	slot_release(h.slot.index)
	free(h)
}

// Called by the backends when the menu went away: `index` was picked, or -1 (dismissed). The
// backend has taken its native menu down.
@(private)
menu_notify :: proc(h: ^Menu_State, index: int) {
	if g_menu != h do return
	g_menu = nil
	defer menu_free(h)
	if index < 0 || index >= len(h.menu.items) || h.menu.items[index].disabled || h.menu.on_select == nil do return
	context = h.ctx
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_select")
	h.menu.on_select(h.menu.user, index)
}

// A popped page's menu closes, calling nothing.
@(private)
menu_close_page :: proc(page: ^Page_State) {
	if g_menu != nil && g_menu.page == page do menu_dismiss(g_menu)
}

// So does a menu anchored in a closing dialog's widgets, or a replaced Scroll child's.
@(private)
menu_close_scope :: proc(s: ^Scope) {
	if g_menu != nil && s != nil && scope_within(g_menu.scope, s) do menu_dismiss(g_menu)
}

// ---- helpers ----

@(private)
strings_clone :: proc(s: []string) -> []string {
	out := make([]string, len(s), nv_heap())
	for x, i in s do out[i] = strings.clone(x, nv_heap())
	return out
}

@(private)
strings_delete :: proc(s: []string) {
	for x in s do delete(x, nv_heap())
	delete(s, nv_heap())
}
