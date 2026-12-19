package main

// The Stock controls page (pushed from Controls): Toggle (a switch, a checkbox, radios), Select, Slider, Segmented, the popup
// menu, linear progress and a multi-line input. Every callback logs what it got.

import fmt "../nv/fmt"
import log "../nv/log"
import nv "../nv"

Stock_Demo :: struct {
	more:     nv.Button_Handle,
	value:    nv.Label_Handle,
	progress: nv.Progress_Handle,
	slider:   nv.Slider_Handle,
	notify:   nv.Toggle_Handle,
	links:    [len(STOCK_LINKS)]nv.Toggle_Handle, // the radios: the page keeps one on
	link:     int,
}

g_stock: ^Stock_Demo // the shown page's, for stock_menu_open

push_stock_demo :: proc() {
	g_stock = new(Stock_Demo)
	nv.push({title = "Stock controls", build = stock_build, user = g_stock, on_pop = proc(user: rawptr) {
		if g_stock == user do g_stock = nil
		free((^Stock_Demo)(user))
	}})
}

// NV_DEMO=stock-menu: the menu, opened as a tap on More… would.
stock_menu_open :: proc() {
	if g_stock != nil do stock_menu(g_stock)
}

// NV_DEMO=stock-form: a dialog taller than a phone in landscape, its first field focused (the
// keyboard, the card's scrolling and the bar above it); stock-form-menu: a menu over it instead.
stock_form_open :: proc(menu := false) {
	fields := make([dynamic]nv.Flex_Child, context.temp_allocator)
	first: nv.Input_Handle
	for name, i in ([]string{"Name", "Host", "Port", "Facility", "App name", "Retry", "Comment"}) {
		in_h := nv.input_create({placeholder = name})
		if i == 0 do first = in_h
		append(&fields, nv.Flex_Child{nv.view(nv.label_create({text = name})), 0}, nv.Flex_Child{nv.view(in_h), 0})
	}
	// The light card's other controls: a Select, a checkbox and a multi-line field.
	append(&fields, nv.Flex_Child{nv.view(nv.select_create({options = STOCK_RANGES, selected = 1})), 0},
		nv.Flex_Child{nv.view(nv.toggle_create({kind = .Checkbox, label = "Use TLS"})), 0},
		nv.Flex_Child{nv.view(nv.input_create({lines = 4, text = "-----BEGIN CERTIFICATE-----\nMIIBszCCAVmgAwIBAgIU"})), 0})
	nv.dialog_show({title = "Add destination", content = nv.view(nv.column_create(fields[:], spacing = 6)), modal = true, light = true,
		buttons = {{title = "Cancel", kind = .Text, on_click = proc(_: rawptr, h: nv.Dialog_Handle) { nv.dialog_close(h) }},
			{title = "Save", kind = .Filled, on_click = proc(_: rawptr, h: nv.Dialog_Handle) { nv.dialog_close(h) }}}})
	if !menu {
		nv.input_focus(first, false)
		return
	}
	nv.menu_show({items = {{title = "Grid", icon = .Done}, {title = "List"}, {title = "Rename", icon = .Edit}, {title = "Delete", icon = .Delete, destructive = true}},
		on_select = proc(_: rawptr, i: int) { log.info("menu:", i) }}, first)
}

STOCK_SIZES := []string{"Small", "Medium", "Large", "Extra large"}
STOCK_RANGES := []string{"Day", "Week", "Month"}
STOCK_LINKS := [3]string{"Wi-Fi", "Ethernet", "USB"}

stock_build :: proc(user: rawptr, page: nv.Page_Handle) -> nv.View {
	d := (^Stock_Demo)(user)
	d.notify = nv.toggle_create({label = "Notifications", on = true, user = d, on_change = proc(user: rawptr, on: bool) {
		log.info("notifications:", on)
	}})
	check := nv.toggle_create({kind = .Checkbox, label = "Keep the screen on", user = d, on_change = proc(user: rawptr, on: bool) {
		d := (^Stock_Demo)(user)
		log.info("keep on:", on)
		nv.toggle_set_enabled(d.notify, !on) // shows a disabled switch
	}})
	links := make([dynamic]nv.Flex_Child, context.temp_allocator)
	for name, i in STOCK_LINKS {
		d.links[i] = nv.toggle_create({kind = .Radio, label = name, on = i == d.link, user = d, on_change = proc(user: rawptr, _: bool) {
			d := (^Stock_Demo)(user)
			for r, i in d.links do if i != d.link && nv.toggle_is_on(r) {
				nv.toggle_set_on(d.links[d.link], false)
				d.link = i
				log.info("link:", STOCK_LINKS[i])
				break
			}
		}})
		append(&links, nv.Flex_Child{nv.view(d.links[i]), 0})
	}
	size := nv.select_create({options = STOCK_SIZES, selected = 1, on_change = proc(_: rawptr, i: int) {
		log.info("size:", STOCK_SIZES[i])
	}})
	d.value = nv.label_create({text = "Volume 40"})
	d.progress = nv.progress_create({linear = true, value = 0.4})
	d.slider = nv.slider_create({max = 100, value = 40, step = 5, user = d,
		on_change = proc(user: rawptr, v: f64) {
			d := (^Stock_Demo)(user)
			nv.label_set_text(d.value, fmt.tprintf("Volume %v", v))
			nv.progress_set_value(d.progress, v / 100)
		},
		on_end = proc(_: rawptr, v: f64) { log.info("volume set:", v) },
	})
	ranges := nv.segmented_create({options = STOCK_RANGES, selected = 0, on_change = proc(_: rawptr, i: int) {
		log.info("range:", STOCK_RANGES[i])
	}})
	spinner := nv.progress_create({linear = true})
	note := nv.input_create({placeholder = "Notes", lines = 4, on_change = proc(_: rawptr, text: string) { log.info("notes:", len(text), "bytes") }})
	d.more = nv.button_create({title = "More…", kind = .Outlined, icon = .More, user = d, on_click = proc(user: rawptr) { stock_menu((^Stock_Demo)(user)) }})

	return nv.view(nv.container_create({
		padding = nv.insets_all(16),
		child = nv.view(nv.column_create({
			{nv.view(d.notify), 0},
			{nv.view(check), 0},
			{nv.view(nv.row_create(links[:], spacing = 16)), 0},
			{nv.view(size), 0},
			{nv.view(d.value), 0},
			{nv.view(d.slider), 0},
			{nv.view(d.progress), 0},
			{nv.view(ranges), 0},
			{nv.view(spinner), 0},
			{nv.view(note), 0},
			{nv.view(d.more), 0},
			{nv.view(nv.container_create({})), 1},
		}, spacing = 12)),
	}))
}

stock_menu :: proc(d: ^Stock_Demo) {
	nv.menu_show({
		items = {
			{title = "Rename", icon = .Edit},
			{title = "Share", icon = .Share},
			{title = "Pinned", checked = true},
			{title = "Archived", disabled = true},
			{title = "Delete", icon = .Delete, destructive = true},
		},
		on_select = proc(_: rawptr, i: int) { log.info("menu:", i) },
	}, d.more)
}
