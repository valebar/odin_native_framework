#+build linux:default
#+private
package nv

// Linux stock controls (controls.odin): a GtkSwitch (with a label: a box, the label expanding, the
// switch at the end), a GtkCheckButton, or one as a radio grouped with a hidden partner (GTK 3: a
// GtkRadioButton); a GtkDropDown (GTK 3: GtkComboBoxText); a GtkScale; a
// linked box of toggle buttons; and a GtkPopover of flat buttons for the menu. A programmatic set
// fires the native change signals too: the core's silent flag, or its comparison with the state
// it has, keeps those quiet. The parents own the widgets, as everywhere in this backend.

import "core:math"
import "core:strconv"
import "core:strings"

_ :: strconv // GTK 3 only

// The rules below, added to the theme's provider once.
@(private = "file") g_controls_css: bool

@(private = "file")
controls_css :: proc() {
	if g_controls_css do return
	g_controls_css = true
	r := &g_theme_linux.rules
	strings.write_string(r, "scale.nv-slider { min-width: 160px; }\n")
	strings.write_string(r, "popover.nv-menu button { padding-left: 10px; padding-right: 16px; }\n")
	strings.write_string(r, "popover.nv-menu button.destructive-action { background: none; border-color: transparent; box-shadow: none; text-shadow: none; color: #e01b24; }\n")
	strings.write_string(r, "popover.nv-menu button.destructive-action:hover, popover.nv-menu button.destructive-action:active { background: alpha(#e01b24, 0.12); }\n")
	theme_css_reload()
}

// ---- Toggle ----

_toggle_init :: proc(h: ^Toggle_State) {
	t := h.toggle
	label := strings.clone_to_cstring(t.label, context.temp_allocator)
	if t.kind == .Checkbox {
		c := gx_check_button_new(label)
		style_widget(c, t.style)
		h.root, h.control = View(c), c
	} else if t.kind == .Radio {
		r, partner := gx_radio_new(label)
		scope_on_dispose(unref_widget, partner)
		style_widget(r, t.style)
		h.root, h.control, h.target = View(r), r, partner
	} else {
		sw := gtk_switch_new()
		gx_show(sw)
		gtk_widget_set_valign(sw, .Center)
		h.control = sw
		if t.label == "" {
			h.root = View(sw)
		} else { // the label at the start, the switch at the end: a stretched toggle is a settings row
			box := gx_box_new(.Horizontal, 12)
			l := gx_label_new(label)
			gtk_label_set_xalign(l, 0)
			gtk_widget_set_hexpand(l, true)
			style_widget(l, t.style)
			gx_box_append(box, l)
			gx_box_append(box, sw)
			h.root = View(box)
		}
	}
	_toggle_update(h, ~{})
	if t.kind != .Switch do g_signal_connect(h.control, "toggled", rawptr(on_toggle_toggled), h)
	else do g_signal_connect(h.control, "notify::active", rawptr(on_switch_active), h)
}

_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	c := (^GtkWidget)(h.control)
	if .On in parts {
		switch h.toggle.kind {
		case .Checkbox: gx_check_button_set_active(c, h.toggle.on)
		case .Radio:    gx_check_button_set_active(h.toggle.on ? c : (^GtkWidget)(h.target), true)
		case .Switch:   gtk_switch_set_active(c, gboolean(h.toggle.on))
		}
	}
	if .Enabled in parts do gtk_widget_set_sensitive((^GtkWidget)(h.root), !h.disabled)
}

@(private = "file")
toggle_changed :: proc(h: ^Toggle_State) {
	c := (^GtkWidget)(h.control)
	on := h.toggle.kind == .Switch ? bool(gtk_switch_get_active(c)) : gx_check_button_get_active(c)
	callback_enter()
	defer callback_exit()
	toggle_notify(h, on) // a programmatic set reports what the core already has: ignored
	_toggle_update(h, {.On}) // the app may have set it back
}

@(private = "file")
on_toggle_toggled :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Toggle_State)(user)
	context = h.ctx
	toggle_changed(h)
}

@(private = "file")
on_switch_active :: proc "c" (_: ^GObject, _: rawptr, user: gpointer) {
	h := (^Toggle_State)(user)
	context = h.ctx
	toggle_changed(h)
}

// ---- Select ----

_select_init :: proc(h: ^Select_State) {
	c: ^GtkWidget
	when NV_GTK == 3 {
		c = gtk_combo_box_text_new()
		gx_show(c)
	} else {
		none := [1]cstring{nil}
		c = gtk_drop_down_new_from_strings(&none[0])
	}
	style_widget(c, h.select.style)
	h.root, h.control = View(c), c
	_select_update(h, ~{})
	g_signal_connect(c, NV_GTK == 3 ? "changed" : "notify::selected", rawptr(on_select_changed), h)
	// A pick, the current option's too, which changes nothing: GTK 3's popup GtkTreeMenu's
	// "menu-activate" (the row's path; hooked once it shows), GTK 4's popup GtkListView's "activate".
	when NV_GTK == 3 {
		g_signal_connect(c, "notify::popup-shown", rawptr(on_select_popup_shown), h)
	} else {
		if list := select_find_list(c); list != nil do g_signal_connect(list, "activate", rawptr(on_select_list_activate), h)
	}
}

when NV_GTK == 3 {
	@(private = "file")
	on_select_popup_shown :: proc "c" (c: ^GtkWidget, _: rawptr, h: ^Select_State) {
		menu := gtk_accessible_get_widget(gtk_combo_box_get_popup_accessible(c))
		if menu == nil || g_object_get_data(menu, "nv-select") != nil || g_type_name_from_instance(menu) != "GtkTreeMenu" do return
		g_object_set_data(menu, "nv-select", h)
		g_signal_connect(menu, "menu-activate", rawptr(on_select_menu_activate), h)
	}

	@(private = "file")
	on_select_menu_activate :: proc "c" (_: rawptr, path: cstring, h: ^Select_State) {
		context = h.ctx
		i, ok := strconv.parse_int(string(path))
		if !ok do return
		callback_enter()
		defer callback_exit()
		select_pick_notify(h, i, changed = true) // "changed" ran first
	}
} else {
	// The GtkListView in the dropdown's popover.
	@(private = "file")
	select_find_list :: proc(w: ^GtkWidget) -> ^GtkWidget {
		for c := gtk_widget_get_first_child(w); c != nil; c = gtk_widget_get_next_sibling(c) {
			if g_type_check_instance_is_a(c, gtk_list_view_get_type()) do return c
			if found := select_find_list(c); found != nil do return found
		}
		return nil
	}

	@(private = "file")
	on_select_list_activate :: proc "c" (_: rawptr, position: guint, h: ^Select_State) {
		context = h.ctx
		callback_enter()
		defer callback_exit()
		select_pick_notify(h, int(position), changed = true) // "notify::selected" ran first
	}
}

_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	c := (^GtkWidget)(h.control)
	if .Options in parts {
		when NV_GTK == 3 {
			gtk_combo_box_text_remove_all(c)
			for o in h.select.options do gtk_combo_box_text_append_text(c, strings.clone_to_cstring(o, context.temp_allocator))
		} else {
			list := make([]cstring, len(h.select.options) + 1, context.temp_allocator)
			for o, i in h.select.options do list[i] = strings.clone_to_cstring(o, context.temp_allocator)
			model := gtk_string_list_new(raw_data(list))
			gtk_drop_down_set_model(c, model)
			g_object_unref(model)
		}
	}
	if .Selected in parts || .Options in parts {
		when NV_GTK == 3 {
			gtk_combo_box_set_active(c, i32(h.select.selected))
		} else {
			gtk_drop_down_set_selected(c, h.select.selected < 0 ? GTK_INVALID_LIST_POSITION : guint(h.select.selected))
		}
	}
	if .Enabled in parts do gtk_widget_set_sensitive(c, !h.disabled)
}

@(private = "file")
select_index :: proc(h: ^Select_State) -> int {
	c := (^GtkWidget)(h.control)
	when NV_GTK == 3 {
		return int(gtk_combo_box_get_active(c))
	} else {
		i := gtk_drop_down_get_selected(c)
		return i == GTK_INVALID_LIST_POSITION ? -1 : int(i)
	}
}

// GTK 3's "changed" (combo, user) and GTK 4's "notify::selected" (object, pspec, user) both start
// with the widget; the pspec is never read, so one handler takes both.
@(private = "file")
on_select_changed :: proc "c" (_: rawptr, a: rawptr, b: rawptr) {
	h := (^Select_State)(NV_GTK == 3 ? a : b)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	select_notify(h, select_index(h))
	if select_index(h) != h.select.selected do _select_update(h, {.Selected}) // the app set it back
}

// ---- Slider ----

// The slider the pointer is down on: its value changes are a drag, the others (keys, the wheel)
// jumps that end at once.
@(private = "file") g_slider_drag: ^Slider_State

_slider_init :: proc(h: ^Slider_State) {
	controls_css()
	s := h.slider
	step := s.step > 0 ? s.step : (s.max - s.min) / 100
	sc := gtk_scale_new_with_range(.Horizontal, s.min, s.max, step)
	gx_show(sc)
	gx_add_css_class(sc, "nv-slider")
	gtk_scale_set_draw_value(sc, false)
	if s.step > 0 {
		digits := i32(0)
		for st := s.step; digits < 6 && abs(st - math.round(st)) > 1e-9; st *= 10 do digits += 1
		gtk_scale_set_digits(sc, digits)
		page := s.step * max(1, math.round((s.max - s.min) / 10 / s.step))
		gtk_range_set_increments(sc, s.step, page)
	} else {
		gtk_range_set_round_digits(sc, -1) // GtkScale rounds to its 1 digit by default
	}
	h.root, h.control = View(sc), sc
	_slider_update(h, ~{})
	scope_on_dispose(proc(data: rawptr) { if g_slider_drag == data do g_slider_drag = nil }, h) // popped mid-drag
	g_signal_connect(sc, "value-changed", rawptr(on_slider_changed), h)
	when NV_GTK == 3 {
		g_signal_connect(sc, "button-press-event", rawptr(on_slider_button), h)
		g_signal_connect(sc, "button-release-event", rawptr(on_slider_button), h)
	} else {
		// The range's own gestures claim the press, which denies a GtkGestureClick on it its
		// "released": a legacy controller sees the raw events in the capture phase.
		ev := gtk_event_controller_legacy_new()
		gtk_event_controller_set_propagation_phase(ev, .Capture)
		g_signal_connect(ev, "event", rawptr(on_slider_event), h)
		gtk_widget_add_controller(sc, ev)
	}
}

_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	sc := (^GtkWidget)(h.control)
	if .Value in parts do gtk_range_set_value(sc, h.slider.value)
	if .Enabled in parts do gtk_widget_set_sensitive(sc, !h.disabled)
}

@(private = "file")
on_slider_changed :: proc "c" (sc: ^GtkWidget, user: gpointer) {
	h := (^Slider_State)(user)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	slider_notify(h, gtk_range_get_value(sc), g_slider_drag != h)
	if gtk_range_get_value(sc) != h.slider.value { // on the step, or set back
		h.silent = true
		gtk_range_set_value(sc, h.slider.value)
		h.silent = false
	}
}

@(private = "file")
slider_pointer :: proc(h: ^Slider_State, down: bool) {
	if down {
		g_slider_drag = h
		return
	}
	if g_slider_drag != h do return
	g_slider_drag = nil
	callback_enter()
	defer callback_exit()
	slider_notify(h, h.slider.value, true)
}

when NV_GTK == 3 {
	@(private = "file") GdkEventButton3 :: struct { type: i32 } // GDK_BUTTON_PRESS 4, GDK_BUTTON_RELEASE 7

	@(private = "file")
	on_slider_button :: proc "c" (_: ^GtkWidget, ev: ^GdkEventButton3, user: gpointer) -> gboolean {
		h := (^Slider_State)(user)
		context = h.ctx
		if ev.type == 4 do slider_pointer(h, true)
		else if ev.type == 7 do slider_pointer(h, false)
		return false
	}
} else {
	@(private = "file")
	on_slider_event :: proc "c" (_: ^GtkEventController, ev: rawptr, user: gpointer) -> gboolean {
		h := (^Slider_State)(user)
		context = h.ctx
		switch gdk_event_get_event_type(ev) {
		case GDK_BUTTON_PRESS, GDK_TOUCH_BEGIN:                    slider_pointer(h, true)
		case GDK_BUTTON_RELEASE, GDK_TOUCH_END, GDK_TOUCH_CANCEL: slider_pointer(h, false)
		}
		return false
	}
}

// ---- Segmented ----

// Set while the backend syncs the buttons: their "toggled" says nothing then.
@(private = "file") g_segmented_sync: bool

_segmented_init :: proc(h: ^Segmented_State) {
	box := gx_box_new(.Horizontal, 0)
	gx_add_css_class(box, "linked")
	gtk_box_set_homogeneous(box, true)
	for o in h.segmented.options {
		b := gtk_toggle_button_new_with_label(strings.clone_to_cstring(o, context.temp_allocator))
		gx_show(b)
		when NV_GTK == 4 do if len(h.cells) > 0 do gtk_toggle_button_set_group(b, (^GtkWidget)(h.cells[0]))
		g_signal_connect(b, "toggled", rawptr(on_segment_toggled), h)
		gx_box_append(box, b)
		append(&h.cells, b)
	}
	h.root, h.control = View(box), box
	_segmented_update(h, ~{})
}

_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	if .Selected in parts do segmented_sync(h)
	if .Enabled in parts do gtk_widget_set_sensitive((^GtkWidget)(h.control), !h.disabled)
}

// The selected segment on, the others off (GTK 4's group turns them off by itself).
@(private = "file")
segmented_sync :: proc(h: ^Segmented_State) {
	was := g_segmented_sync
	g_segmented_sync = true
	defer g_segmented_sync = was
	if s := h.segmented.selected; s >= 0 do gtk_toggle_button_set_active((^GtkWidget)(h.cells[s]), true)
	for c, i in h.cells do if i != h.segmented.selected do gtk_toggle_button_set_active((^GtkWidget)(c), false)
}

@(private = "file")
on_segment_toggled :: proc "c" (b: ^GtkWidget, user: gpointer) {
	h := (^Segmented_State)(user)
	context = h.ctx
	if g_segmented_sync do return
	i := -1
	for c, j in h.cells do if c == b do i = j
	callback_enter()
	defer callback_exit()
	if gtk_toggle_button_get_active(b) {
		segmented_notify(h, i)
	} else if NV_GTK == 4 {
		return // the group turning off the one a click left
	} // else GTK 3's plain toggles: a click on the selected one turned it off; the sync turns it on
	segmented_sync(h)
}

// ---- Menu ----

// The native side of a shown menu. The popover answers from an idle after its "closed", which
// also frees this; a core close (_menu_close) detaches the popover at once, since its anchor may
// go with a popped page before the idle runs, and leaves the idle nothing to answer.
@(private = "file") Linux_Menu :: struct {
	h:        ^Menu_State, // nil once the core closed it
	popover:  ^GtkWidget,  // ours (a reference)
	picked:   int,
	queued:   bool,        // the answer's idle is queued
	detached: bool,
	tick:     guint,       // GTK 4: the anchor's tick callback while the page slides
}

_menu_show :: proc(h: ^Menu_State) {
	controls_css()
	m := new(Linux_Menu, nv_heap())
	m.h, m.picked = h, -1
	h.native = m
	p := gx_popover_new((^GtkWidget)(h.anchor))
	m.popover = p
	gx_add_css_class(p, "nv-menu")
	gtk_popover_set_position(p, GTK_POS_BOTTOM)
	box := gx_box_new(.Vertical, 0)
	for it, i in h.menu.items {
		b := gx_button_new()
		gx_add_css_class(b, "flat")
		if it.destructive do gx_add_css_class(b, "destructive-action")
		row := gx_box_new(.Horizontal, 8)
		if icon := gtk_icon_names[it.icon]; icon != "" {
			img := gx_image_new_from_icon_name(icon)
			gx_image_set_pixel_size(img, 16)
			gx_box_append(row, img)
		}
		l := gx_label_new(strings.clone_to_cstring(it.title, context.temp_allocator))
		gtk_label_set_xalign(l, 0)
		gtk_widget_set_hexpand(l, true)
		gx_box_append(row, l)
		if it.checked {
			img := gx_image_new_from_icon_name("nv-check-symbolic")
			gx_image_set_pixel_size(img, 16)
			gx_box_append(row, img)
		}
		gx_button_set_child(b, row)
		gtk_widget_set_sensitive(b, !it.disabled)
		g_object_set_data(b, "nv-index", rawptr(uintptr(i)))
		g_signal_connect(b, "clicked", rawptr(on_menu_item), m)
		gx_box_append(box, b)
	}
	gx_popover_set_child(p, box)
	// An empty rect (the anchor not laid out yet): GTK points at the anchor's whole allocation.
	if h.rect.w > 0 || h.rect.h > 0 {
		r := GdkRectangle{i32(h.rect.x), i32(h.rect.y), max(i32(h.rect.w), 1), max(i32(h.rect.h), 1)}
		gtk_popover_set_pointing_to(p, &r)
	}
	g_signal_connect(p, "closed", rawptr(on_menu_closed), m)
	gtk_popover_popup(p) // shows it later, on the next frame: "closed" never comes inside this call
	// GTK 4 places a popover again only when its parent's allocate presents it: during a slide
	// (a menu shown as its page comes in) it follows the anchor frame by frame.
	when NV_GTK == 4 do if gtk_stack_get_transition_running(g_linux.stack) {
		m.tick = gtk_widget_add_tick_callback((^GtkWidget)(h.anchor), rawptr(menu_follow), m, nil)
	}
}

when NV_GTK == 4 {
	@(private = "file")
	menu_follow :: proc "c" (_: ^GtkWidget, _: rawptr, user: gpointer) -> gboolean {
		m := (^Linux_Menu)(user)
		gtk_popover_present(m.popover)
		if gtk_stack_get_transition_running(g_linux.stack) do return true
		m.tick = 0
		return G_SOURCE_REMOVE
	}
}

_menu_close :: proc(h: ^Menu_State) {
	m := (^Linux_Menu)(h.native)
	if m == nil do return
	m.h = nil
	h.native = nil
	menu_detach(m) // "closed" queues the idle, which only frees m now
	if !m.queued do menu_queue(m)
}

@(private = "file")
menu_detach :: proc(m: ^Linux_Menu) {
	if m.detached do return
	m.detached = true
	if m.tick != 0 {
		gtk_widget_remove_tick_callback(gtk_widget_get_parent(m.popover), m.tick)
		m.tick = 0
	}
	gtk_popover_popdown(m.popover)
	gx_popover_detach(m.popover)
}

@(private = "file")
menu_queue :: proc(m: ^Linux_Menu) {
	m.queued = true
	g_idle_add_full(GDK_PRIORITY_REDRAW, menu_idle, m, nil)
}

@(private = "file")
on_menu_item :: proc "c" (b: ^GtkWidget, user: gpointer) {
	m := (^Linux_Menu)(user)
	if m.queued || m.h == nil do return
	m.picked = int(uintptr(g_object_get_data(b, "nv-index")))
	gtk_popover_popdown(m.popover) // "closed" follows
}

@(private = "file")
on_menu_closed :: proc "c" (_: ^GtkWidget, user: gpointer) {
	m := (^Linux_Menu)(user)
	if m.queued do return
	context = g_linux.ctx
	menu_queue(m)
}

// Answers (unless the core closed it), then lets the popover go.
@(private = "file")
menu_idle :: proc "c" (user: gpointer) -> gboolean {
	m := (^Linux_Menu)(user)
	context = g_linux.ctx
	g_signal_handlers_disconnect_matched(m.popover, G_SIGNAL_MATCH_DATA, 0, 0, nil, nil, m)
	menu_detach(m) // first: on_select may pop the anchor's page
	if h := m.h; h != nil {
		m.h = nil
		h.native = nil
		callback_enter()
		menu_notify(h, m.picked)
		callback_exit()
	}
	g_object_unref(m.popover)
	free(m, nv_heap())
	return G_SOURCE_REMOVE
}
