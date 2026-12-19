package main

// The Controls page: the native widgets' styles and the stock controls, one of each, as the
// click-through for the native widgets plan, in a Scroll whose content a pull or the Rebuild
// button builds again. Every callback logs what it got.

import fmt "../nv/fmt"
import log "../nv/log"
import nv "../nv"

Controls_Demo :: struct {
	scroll:   nv.Scroll_Handle,
	tint:     nv.Canvas_Handle, // a see-through overlay: a blue tint and a card over the page
	builds:   int,
	disabled: nv.Button_Handle,
	enabled:  bool,
	star:     nv.Button_Handle, // an Icon button whose colour flips on each tap
	starred:  bool,
}

push_controls_demo :: proc() -> ^Controls_Demo {
	d := new(Controls_Demo)
	nv.push({title = "Controls", build = controls_build, user = d, on_pop = proc(user: rawptr) {
		free((^Controls_Demo)(user))
	}})
	return d
}

controls_build :: proc(user: rawptr, page: nv.Page_Handle) -> nv.View {
	d := (^Controls_Demo)(user)
	d.scroll = nv.scroll_create({build = controls_content, user = d, on_refresh = proc(user: rawptr) {
		log.info("refreshed")
		nv.scroll_rebuild((^Controls_Demo)(user).scroll)
	}})
	// The walkthrough's look: the page shows through a 30 % blue tint, a card on it; a tap hides it.
	d.tint = nv.canvas_create({see_through = true, user = d, on_draw = proc(_: rawptr, p: ^nv.Painter, w, h: f64) {
		nv.fill_rect(p, 0, 0, w, h, {0.13, 0.59, 0.95, 0.3})
		cw := min(w - 32, 280)
		x, y := (w - cw) / 2, h / 3
		fill_round_rect(p, x, y, cw, 80, 10, {1, 1, 1, 1})
		nv.draw_text(p, "Seen through", x + 16, y + 16, {size = 17, weight = .Bold, color = {0, 0, 0, 1}})
		nv.draw_text(p, "Tap to hide", x + 16, y + 46, {color = {0.4, 0.4, 0.4, 1}})
	}, on_pointer = proc(user: rawptr, kind: nv.Pointer, _, _: f64) {
		if kind != .Up do return
		log.info("tint hidden")
		nv.view_set_hidden((^Controls_Demo)(user).tint, true)
	}})
	nv.view_set_auto(d.tint, "", key = "tint")
	nv.view_set_hidden(d.tint, true)
	return nv.view(nv.stack_create({{view = nv.view(d.scroll), h = .Fill, v = .Fill}, {view = nv.view(d.tint), h = .Fill, v = .Fill}}))
}

// A rounded rectangle from two rects and four quarter circles.
@(private = "file")
fill_round_rect :: proc(p: ^nv.Painter, x, y, w, h, r: f64, c: nv.Color) {
	nv.fill_rect(p, x + r, y, w - 2 * r, h, c)
	nv.fill_rect(p, x, y + r, w, h - 2 * r, c)
	for corner in ([4][2]f64{{x, y}, {x + w - 2 * r, y}, {x, y + h - 2 * r}, {x + w - 2 * r, y + h - 2 * r}}) {
		nv.fill_ellipse(p, corner.x, corner.y, 2 * r, 2 * r, c)
	}
}

controls_show_tint :: proc(d: ^Controls_Demo) {
	log.info("tint shown")
	nv.view_set_hidden(d.tint, false)
}

// The Scroll's content, built again on a pull or by its Rebuild button.
controls_content :: proc(user: rawptr, _: nv.Scroll_Handle) -> nv.View {
	d := (^Controls_Demo)(user)
	d.builds += 1
	built := nv.row_create({
		{nv.view(nv.label_create({text = fmt.tprintf("Built %d times", d.builds)})), 1},
		{nv.view(nv.button_create({title = "Tint", kind = .Text, user = d, on_click = proc(user: rawptr) { controls_show_tint((^Controls_Demo)(user)) }})), 0},
		{nv.view(nv.button_create({title = "Rebuild", kind = .Text, user = d, on_click = proc(user: rawptr) {
			log.info("rebuild")
			nv.scroll_rebuild((^Controls_Demo)(user).scroll)
		}})), 0},
	}, spacing = 8)
	wrap := nv.label_create({text = "A long label that wraps at the page's width, so its height follows the lines it needs.", wrap = true})
	center := nv.label_create({text = "Centred", align = .Center})
	end := nv.label_create({text = "End aligned", align = .End})

	@(static) names := [?]string{"Default", "Filled", "Text", "Outlined", "Disabled"}
	clicked :: proc(user: rawptr) { log.info("clicked:", (^string)(user)^) }
	kinds := nv.row_create({
		{nv.view(nv.button_create({title = "Default", on_click = clicked, user = &names[0]})), 1},
		{nv.view(nv.button_create({title = "Filled", kind = .Filled, icon = .Add, on_click = clicked, user = &names[1]})), 1},
	}, spacing = 8)
	kinds2 := nv.row_create({
		{nv.view(nv.button_create({title = "Text", kind = .Text, on_click = clicked, user = &names[2]})), 1},
		{nv.view(nv.button_create({title = "Outlined", kind = .Outlined, icon = .Star, on_click = clicked, user = &names[3]})), 1},
	}, spacing = 8)

	d.disabled = nv.button_create({title = "Disabled", kind = .Filled, on_click = clicked, user = &names[4]})
	nv.button_set_enabled(d.disabled, d.enabled)
	toggle := nv.button_create({title = "Enable", kind = .Outlined, user = d, on_click = proc(user: rawptr) {
		d := (^Controls_Demo)(user)
		d.enabled = !d.enabled
		nv.button_set_enabled(d.disabled, d.enabled)
		log.info("disabled button enabled:", d.enabled)
	}})
	enable_row := nv.row_create({{nv.view(d.disabled), 1}, {nv.view(toggle), 1}}, spacing = 8)

	// Icon buttons, each in Material's 48 box: an icon whose colour flips, a red one, a disabled one
	// and a title glyph in the style's size.
	icon_box :: proc(b: nv.Button_Handle) -> nv.View {
		return nv.view(nv.container_create({child = nv.view(b), width = 48, height = 48}))
	}
	d.star = nv.button_create({kind = .Icon, icon = .Star, color = d.starred ? {1, 0.6, 0, 1} : {}, user = d, on_click = proc(user: rawptr) {
		d := (^Controls_Demo)(user)
		d.starred = !d.starred
		nv.button_set_color(d.star, d.starred ? {1, 0.6, 0, 1} : {})
		log.info("starred:", d.starred)
	}})
	nv.view_set_auto(d.star, "", key = "star", tooltip = "Star")
	off := nv.button_create({kind = .Icon, icon = .Settings})
	nv.button_set_enabled(off, false)
	@(static) icon_names := [?]string{"Delete", "Glyph"}
	icons := nv.row_create({
		{icon_box(d.star), 0},
		{icon_box(nv.button_create({kind = .Icon, icon = .Delete, color = {0.8, 0.1, 0.1, 1}, on_click = clicked, user = &icon_names[0]})), 0},
		{icon_box(off), 0},
		{icon_box(nv.button_create({kind = .Icon, title = "?", style = {size = 22, weight = .Bold}, on_click = clicked, user = &icon_names[1]})), 0},
	}, spacing = 4)
	more := make([dynamic]nv.Flex_Child, context.temp_allocator)
	for icon in ([]nv.Icon{.Copy, .Upload, .Save, .Swap, .Lock_Reset}) do append(&more, nv.Flex_Child{icon_box(nv.button_create({kind = .Icon, icon = icon})), 0})
	icons2 := nv.row_create(more[:], spacing = 4)

	// Tap rows (Flutter's InkWell) open the next pages: a plain one, and a card whose Icon button
	// keeps its own taps.
	@(static) card_button := "Text card's button"
	stock_row := nv.container_create({
		child = nv.view(nv.label_create({text = "Stock controls…"})), padding = {16, 6, 16, 6},
		on_tap = proc(_: rawptr) { push_stock_demo() },
	})
	nv.view_set_auto(stock_row, "", key = "stock-row")
	info := nv.button_create({kind = .Icon, icon = .Help, on_click = clicked, user = &card_button})
	text_card := nv.container_create({
		child = nv.view(nv.row_create({
			{nv.view(nv.label_create({text = "Text…"})), 1},
			{nv.view(nv.container_create({child = nv.view(info), width = 40, height = 40})), 0},
		})),
		padding = {16, 0, 0, 0}, radius = 12, color = {0.5, 0.5, 0.5, 0.15}, ink = {0, 0.48, 1, 0.25},
		on_tap = proc(_: rawptr) { push_text_demo() },
	})

	ask := nv.button_create({title = "Delete…", kind = .Text, color = {0.8, 0.1, 0.1, 1}, icon = .Delete, on_click = proc(_: rawptr) { controls_ask_delete() }})
	pick := nv.button_create({title = "Pick…", kind = .Text, on_click = proc(_: rawptr) { controls_pick() }})

	return nv.view(nv.container_create({
		padding = nv.insets_all(16),
		child = nv.view(nv.column_create({
			{nv.view(built), 0},
			{nv.view(wrap), 0},
			{nv.view(center), 0},
			{nv.view(end), 0},
			{nv.view(kinds), 0},
			{nv.view(kinds2), 0},
			{nv.view(enable_row), 0},
			{nv.view(icons), 0},
			{nv.view(icons2), 0},
			{nv.view(nv.row_create({{nv.view(ask), 0}, {nv.view(pick), 0}}, spacing = 8)), 0},
			{nv.view(stock_row), 0},
			{nv.view(text_card), 0},
		}, spacing = 12)),
	}))
}

// A dialog with 30 tap rows in a Scroll at most 240 high; a row logs its pick and closes it.
@(private = "file") g_pick: nv.Dialog_Handle

// `at_end`: scrolled to the last row before it is first laid out.
controls_pick :: proc(at_end := false) {
	rows := make([]nv.Flex_Child, 30, context.temp_allocator)
	for &r, i in rows {
		r = {nv.view(nv.container_create({
			child = nv.view(nv.label_create({text = fmt.tprintf("Item %d", i + 1)})), padding = {16, 12, 16, 12}, user = rawptr(uintptr(i + 1)),
			on_tap = proc(user: rawptr) {
				log.info("picked: item", uintptr(user))
				nv.dialog_close(g_pick)
			},
		})), 0}
	}
	list := nv.scroll_create({child = nv.view(nv.column_create(rows)), max_height = 240})
	g_pick = nv.dialog_show({
		title = "Pick an item",
		content = nv.view(list),
		buttons = {{title = "Cancel", kind = .Text, on_click = proc(_: rawptr, h: nv.Dialog_Handle) { nv.dialog_close(h) }}},
	})
	if at_end do nv.scroll_to(list, max(f64))
}

controls_ask_delete :: proc() {
	nv.dialog_show({
		title = "Delete the recording?",
		content = nv.view(nv.label_create({text = "The file and its markers are removed from the device. This can't be undone.", wrap = true})),
		modal = true,
		buttons = {
			{title = "Cancel", kind = .Text, on_click = proc(_: rawptr, h: nv.Dialog_Handle) { log.info("delete: cancel"); nv.dialog_close(h) }},
			{title = "Delete", kind = .Text, color = {0.8, 0.1, 0.1, 1}, on_click = proc(_: rawptr, h: nv.Dialog_Handle) { log.info("delete: confirmed"); nv.dialog_close(h) }},
		},
	})
}
