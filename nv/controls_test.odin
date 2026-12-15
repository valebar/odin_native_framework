#+build-project-name nv
#+build !js
package nv

// Step 3 of the native widgets plan: Toggle, Select, Slider, Segmented, the popup menu, linear
// progress and multi-line inputs.

import "core:fmt"
import "core:testing"

@(private = "file")
Got :: struct {
	calls: [dynamic]string, // temp
}

@(private = "file")
got_on :: proc(user: rawptr, on: bool) {
	g := (^Got)(user)
	append(&g.calls, fmt.aprintf("on %v", on, allocator = context.allocator))
}

@(private = "file")
got_index :: proc(user: rawptr, index: int) {
	g := (^Got)(user)
	append(&g.calls, fmt.aprintf("index %d", index))
}

@(private = "file")
got_value :: proc(user: rawptr, value: f64) {
	g := (^Got)(user)
	append(&g.calls, fmt.aprintf("change %v", value))
}

@(private = "file")
got_end :: proc(user: rawptr, value: f64) {
	g := (^Got)(user)
	append(&g.calls, fmt.aprintf("end %v", value))
}

@(private = "file")
got_free :: proc(g: ^Got) {
	for c in g.calls do delete(c)
	delete(g.calls)
}

@(private = "file")
expect_calls :: proc(t: ^testing.T, g: ^Got, want: ..string, loc := #caller_location) {
	ok := len(g.calls) == len(want)
	if ok do for c, i in g.calls do if c != want[i] do ok = false
	testing.expectf(t, ok, "calls %v, want %v", g.calls, want, loc = loc)
	for c in g.calls do delete(c)
	clear(&g.calls)
}

// A toggle: the backend hears of every set, a set calls nothing, the user's flip calls on_change
// (not when disabled, though the state follows); a dead handle does nothing.
@(test)
test_toggle :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root, b := Mock_Page{name = "Root"}, Mock_Page{name = "B"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	callback_enter()
	push(mock_page(&b))
	tg := toggle_create({kind = .Checkbox, label = "Wifi", on = true, on_change = got_on, user = &g})
	callback_exit()
	mock_log_clear()

	toggle_set_on(tg, false)
	toggle_set_on(tg, false) // no change
	expect_log(t, "toggle_set_on Wifi false")
	testing.expect(t, !toggle_is_on(tg))
	expect_calls(t, &g)

	toggle_notify(state(tg), true)
	expect_calls(t, &g, "on true")
	toggle_notify(state(tg), true) // the same state again: nothing
	expect_calls(t, &g)

	toggle_set_enabled(tg, false)
	expect_log(t, "toggle_set_enabled Wifi false")
	toggle_notify(state(tg), false)
	expect_calls(t, &g)
	testing.expect(t, !toggle_is_on(tg))

	callback_enter()
	pop()
	callback_exit()
	mock_log_clear()
	toggle_set_on(tg, true)
	testing.expect(t, !toggle_is_on(tg))
	expect_log(t)
}

// A radio: the user only turns it on (a report of off is dropped and the control set back), the
// app turns it off.
@(test)
test_toggle_radio :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	callback_enter()
	r := toggle_create({kind = .Radio, label = "Low", on_change = got_on, user = &g})
	callback_exit()
	expect_log(t, "toggle_init Radio Low false")

	toggle_notify(state(r), true)
	expect_calls(t, &g, "on true")
	toggle_notify(state(r), false)
	expect_calls(t, &g)
	testing.expect(t, toggle_is_on(r))

	toggle_set_on(r, false)
	expect_log(t, "toggle_set_on Low false")
	testing.expect(t, !toggle_is_on(r))
}

// The tester: a tap turns a radio on, a tap on the one that is on does nothing; the app keeps the
// group.
@(test)
test_tester_radio :: proc(t: ^testing.T) {
	@(static) radios: [2]Toggle_Handle
	@(static) picks: int
	picks = 0
	w := tester_begin(t)
	tester_run(w, {title = "R", build = proc(_: rawptr, _: Page_Handle) -> View {
		pick :: proc(user: rawptr, on: bool) {
			picks += 1
			i := int(uintptr(user))
			toggle_set_on(radios[1 - i], false)
		}
		radios[0] = toggle_create({kind = .Radio, label = "Low", on = true, on_change = pick, user = rawptr(uintptr(0))})
		radios[1] = toggle_create({kind = .Radio, label = "High", on_change = pick, user = rawptr(uintptr(1))})
		return view(column_create({{view(radios[0]), 0}, {view(radios[1]), 0}}))
	}})
	e, _ := tester_element(w, find_text("High"))
	testing.expect_value(t, e.type, "Radio")
	testing.expect_value(t, e.value, Auto_Value.Off)
	testing.expect(t, tester_tap(w, find_text("High")))
	testing.expect_value(t, picks, 1)
	testing.expect(t, toggle_is_on(radios[1]) && !toggle_is_on(radios[0]))
	testing.expect(t, tester_tap(w, find_text("High")))
	testing.expect_value(t, picks, 1)
	testing.expect(t, toggle_is_on(radios[1]))
	tester_end(w)
}

// A select copies its options, keeps the selection in range, and calls on_change only for the
// user's pick of another option; sets go to the backend silent.
@(test)
test_select :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	opts := []string{"A", "B", "C"}
	callback_enter()
	s := select_create({options = opts, selected = 7, on_change = got_index, user = &g})
	callback_exit()
	expect_log(t, "select_init [\"A\", \"B\", \"C\"] -1")
	testing.expect_value(t, select_selected(s), -1)

	select_notify(state(s), 1)
	expect_calls(t, &g, "index 1")
	select_notify(state(s), 1)
	select_notify(state(s), 3) // out of range
	expect_calls(t, &g)

	select_set_selected(s, 2)
	expect_log(t, "select_set_selected 2")
	expect_calls(t, &g)

	more := []string{"X", "Y"}
	select_set_options(s, more, 1)
	more[0] = "changed"
	expect_log(t, "select_set_options [\"X\", \"Y\"]", "select_set_selected 1")
	testing.expect_value(t, state(s).select.options[0], "X")

	select_set_enabled(s, false)
	expect_log(t, "select_set_enabled false")
	select_notify(state(s), 0)
	expect_calls(t, &g)
	testing.expect_value(t, select_selected(s), 0)
}

@(private = "file")
got_pick :: proc(user: rawptr, index: int) {
	g := (^Got)(user)
	append(&g.calls, fmt.aprintf("pick %d", index))
}

// A pick calls on_change for another option, then on_pick, the current option's too; a set or a
// change event calls no on_pick, a disabled select nothing.
@(test)
test_select_pick :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	callback_enter()
	s := select_create({options = {"A", "B"}, selected = 0, on_change = got_index, on_pick = got_pick, user = &g})
	callback_exit()
	expect_log(t, "select_init [\"A\", \"B\"] 0")

	select_pick_notify(state(s), 1)
	expect_calls(t, &g, "index 1", "pick 1")
	select_pick_notify(state(s), 1)
	expect_calls(t, &g, "pick 1")
	select_pick_notify(state(s), 2) // out of range
	select_notify(state(s), 0)
	expect_calls(t, &g, "index 0")
	select_set_selected(s, 1)
	expect_log(t, "select_set_selected 1")
	expect_calls(t, &g)

	select_set_enabled(s, false)
	expect_log(t, "select_set_enabled false")
	select_pick_notify(state(s), 1)
	expect_calls(t, &g)
}

// A slider snaps to its range and steps; a drag calls on_change per new value and on_end once; a
// jump (a tap, a key) calls on_change then on_end; a set calls nothing.
@(test)
test_slider :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	callback_enter()
	s := slider_create({min = 0, max = 10, value = 3.3, step = 1, on_change = got_value, on_end = got_end, user = &g})
	bad := slider_create({min = 5, max = 5, value = 9})
	callback_exit()
	expect_log(t, "slider_init 0 10 3 1", "slider_init 5 6 6 0")
	testing.expect_value(t, slider_value(bad), 6)

	h := state(s)
	slider_notify(h, 4.2, false)
	slider_notify(h, 4.4, false) // still 4
	slider_notify(h, 5.6, false)
	slider_notify(h, 5.9, true)
	expect_calls(t, &g, "change 4", "change 6", "end 6")

	slider_notify(h, 12, true)
	expect_calls(t, &g, "change 10", "end 10")

	slider_set_value(s, -3)
	expect_log(t, "slider_set_value 0")
	expect_calls(t, &g)
	testing.expect_value(t, slider_value(s), 0)

	slider_set_enabled(s, false)
	expect_log(t, "slider_set_enabled false")
	slider_notify(h, 3, true)
	expect_calls(t, &g)
}

@(test)
test_segmented :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	callback_enter()
	s := segmented_create({options = {"Day", "Week"}, selected = 0, on_change = got_index, user = &g})
	callback_exit()
	expect_log(t, "segmented_init [\"Day\", \"Week\"] 0")
	segmented_notify(state(s), 1)
	segmented_notify(state(s), 1)
	expect_calls(t, &g, "index 1")
	segmented_set_selected(s, 0)
	expect_log(t, "segmented_set_selected 0")
	expect_calls(t, &g)
	testing.expect_value(t, segmented_selected(s), 0)
}

// A menu copies its items and points at its anchor; a pick calls on_select, a dismissal and a
// disabled item nothing; a second menu closes the first; a pop closes the page's menu.
@(test)
test_menu :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root, b := Mock_Page{name = "Root"}, Mock_Page{name = "B"}
	mock_launch(&root)
	g: Got
	defer got_free(&g)
	anchor := root.label // the page's root: 400 × 600
	mock_page_size(400, 600)
	mock_log_clear()

	items := []Menu_Item{{title = "Edit", checked = true}, {title = "Off", disabled = true}, {title = "Delete", destructive = true}}
	callback_enter()
	m := menu_show({items = items, on_select = got_index, user = &g}, anchor)
	callback_exit()
	items[0].title = "changed"
	expect_log(t, "menu_show label Root Edit*,Off-,Delete! 0 0 400 600")
	testing.expect_value(t, state(m).menu.items[0].title, "Edit")

	mock_menu_answer(2)
	expect_calls(t, &g, "index 2")
	testing.expect(t, g_menu == nil && state(m) == nil)

	callback_enter()
	menu_show({items = items, on_select = got_index, user = &g}, anchor, {10, 20, 30, 40})
	callback_exit()
	mock_menu_answer(1) // disabled
	mock_log_clear()
	expect_calls(t, &g)

	callback_enter()
	first := menu_show({items = items, on_select = got_index, user = &g}, anchor)
	menu_show({items = items, on_select = got_index, user = &g}, anchor, {1, 2, 3, 4})
	callback_exit()
	expect_log(t, "menu_show label Root changed*,Off-,Delete! 0 0 400 600", "menu_close", "menu_show label Root changed*,Off-,Delete! 1 2 3 4")
	testing.expect(t, state(first) == nil)
	mock_menu_answer(-1)
	expect_calls(t, &g)

	callback_enter()
	push(mock_page(&b))
	menu_show({items = items, on_select = got_index, user = &g}, anchor)
	mock_log_clear()
	pop()
	callback_exit()
	testing.expect(t, g_menu == nil && mock.menu == nil)
	expect_calls(t, &g)

	callback_enter()
	m = menu_show({items = items, on_select = got_index, user = &g}, anchor)
	callback_exit()
	menu_close(m)
	menu_close(m) // dead
	testing.expect(t, g_menu == nil && mock.menu == nil)
}

// Linear progress is a canvas in a Container `stroke` high, as wide as its parent lays it out;
// a multi-line input tells the backend its lines.
@(test)
test_linear_progress_and_multiline_input :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	p := progress_create({linear = true, value = 0.5})
	mock_log_clear()
	field := input_create({text = "a", lines = 4})
	expect_log(t, "input_init a lines 4")
	col := column_create({{view(p), 0}, {view(field), 0}})
	callback_exit()
	testing.expect_value(t, state(p).container.container.height, 4)
	node_place(g_nodes[view(col)], {0, 0, 300, 500})
	testing.expect_value(t, g_nodes[view(p)].rect, Rect{0, 0, 300, 4})
}

// The tester: a tap flips a toggle and moves a slider or a segment; tester_select, tester_slide
// and the menu procs play the user; the snapshot names the controls and their state.
@(test)
test_tester_controls :: proc(t: ^testing.T) {
	@(static) g: Got
	@(static) more: Button_Handle
	g = {}
	defer got_free(&g)
	w := tester_begin(t)
	tester_run(w, {title = "C", build = proc(_: rawptr, _: Page_Handle) -> View {
		more = button_create({title = "More"})
		return view(column_create({
			{view(toggle_create({label = "Dark", on_change = got_on, user = &g})), 0},
			{view(select_create({options = {"Low", "High"}, selected = 0, on_change = got_index, user = &g})), 0},
			{view(slider_create({max = 100, on_change = got_value, on_end = got_end, user = &g})), 0},
			{view(segmented_create({options = {"A", "B"}, selected = 0, on_change = got_index, user = &g})), 0},
			{view(more), 0},
			{view(input_create({lines = 3})), 0},
			{view(container_create({})), 1},
		}))
	}})
	e, _ := tester_element(w, find_type("Switch"))
	testing.expect_value(t, e.value, Auto_Value.Off)
	testing.expect_value(t, e.text, "Dark")
	testing.expect(t, tester_tap(w, find_type("Switch")))
	e, _ = tester_element(w, find_type("Switch"))
	testing.expect_value(t, e.value, Auto_Value.On)
	expect_calls(t, &g, "on true")

	testing.expect(t, tester_select(w, find_type("DropdownButton"), 1))
	testing.expect_value(t, tester_text(w, find_type("DropdownButton")), "High")
	expect_calls(t, &g, "index 1")

	testing.expect(t, tester_slide(w, find_type("Slider"), 50, steps = 2))
	expect_calls(t, &g, "change 25", "change 50", "end 50")
	s, _ := tester_element(w, find_type("Slider"))
	testing.expect(t, tester_tap_at(w, s.rect[0] + s.rect[2] * 0.75, s.rect[1] + s.rect[3] / 2))
	expect_calls(t, &g, "change 75", "end 75")

	seg, _ := tester_element(w, find_type("SegmentedButton"))
	testing.expect(t, tester_tap_at(w, seg.rect[0] + seg.rect[2] * 0.75, seg.rect[1] + seg.rect[3] / 2))
	expect_calls(t, &g, "index 1")
	testing.expect_value(t, tester_text(w, find_type("SegmentedButton")), "B")

	menu_show({items = {{title = "One"}, {title = "Two", checked = true}}, on_select = got_index, user = &g}, more)
	items := tester_menu_items(w)
	testing.expect(t, len(items) == 2 && items[1] == "Two")
	testing.expect(t, !tester_menu_checked(w, "One") && tester_menu_checked(w, "Two"))
	testing.expect(t, tester_menu_choose(w, "Two"))
	expect_calls(t, &g, "index 1")
	testing.expect(t, tester_menu_items(w) == nil)
	menu_show({items = {{title = "One"}}, on_select = got_index, user = &g}, more)
	testing.expect(t, tester_menu_dismiss(w))
	expect_calls(t, &g)

	// A multi-line field takes newlines, `lines` high.
	testing.expect(t, tester_enter_text(w, find_type("TextField"), "a\nb"))
	testing.expect_value(t, tester_text(w, find_type("TextField")), "a\nb")
	f, _ := tester_element(w, find_type("TextField"))
	testing.expect_value(t, f.rect[3], 68)
	tester_end(w)
}

// Review fixes: an app closing its menu inside on_select, and a menu anchored in a dialog's own
// widgets closing with the dialog.
@(test)
test_menu_close_in_select_and_with_dialog :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	@(static) shown: Menu_Handle
	callback_enter()
	shown = menu_show({items = {{title = "A"}}, on_select = proc(_: rawptr, _: int) { menu_close(shown) }}, root.label)
	callback_exit()
	mock_menu_answer(0) // menu_close inside: no double free
	testing.expect(t, g_menu == nil && state(shown) == nil)

	@(static) anchor: Label_Handle
	callback_enter()
	d := dialog_show({build = proc(_: rawptr, _: Dialog_Handle) -> View {
		anchor = label_create({text = "in dialog"})
		return view(anchor)
	}})
	callback_exit()
	callback_enter()
	menu_show({items = {{title = "A"}}}, anchor)
	callback_exit()
	mock_log_clear()
	dialog_close(d)
	testing.expect(t, g_menu == nil && mock.menu == nil)
}
