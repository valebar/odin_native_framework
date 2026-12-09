#+build-project-name nv
#+build !js
package nv

// Handles the app kept past their page or dialog: once the scope is gone, every public proc that
// takes one does nothing, also when a new widget took the slot (see Handle).

import "core:testing"

@(private = "file")
Dead_Page :: struct {
	page:      Page_Handle,
	label:     Label_Handle,
	button:    Button_Handle,
	input:     Input_Handle,
	container: Container_Handle,
	layout:    Layout_Handle,
	canvas:    Canvas_Handle,
	image:     Image_Handle,
	progress:  Progress_Handle,
	list:      List_Handle,
	stack:     Stack_Handle,
	scaffold:  Scaffold_Handle,
	column:    Flex_Handle,
}

@(private = "file")
dead_page_build :: proc(user: rawptr, page: Page_Handle) -> View {
	d := (^Dead_Page)(user)
	d.page = page
	d.label = label_create({text = "a"})
	d.button = button_create({title = "b"})
	d.input = input_create({})
	d.canvas = canvas_create({on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {}})
	d.image = image_create({})
	d.progress = progress_create({})
	d.list = list_create({count = proc(_: rawptr) -> int { return 0 }, item = proc(_: rawptr, _: int) -> Item { return {} }})
	d.layout = layout_create({child = view(d.canvas)})
	d.container = container_create({child = view(d.label)})
	d.stack = stack_create({{view = view(d.button)}})
	d.column = column_create({{view(d.container), 0}, {view(d.layout), 1}, {view(d.input), 0}, {view(d.image), 0},
		{view(d.progress), 0}, {view(d.list), 1}, {view(d.stack), 0}})
	d.scaffold = scaffold_create({body = view(d.column)})
	return view(d.scaffold)
}

// Every public proc that takes one of the page's handles, as an async callback would after the pop.
@(private = "file")
dead_page_poke :: proc(t: ^testing.T, d: ^Dead_Page) {
	callback_enter()
	defer callback_exit()
	label_set_text(d.label, "x")
	button_set_title(d.button, "x")
	input_set_text(d.input, "x")
	input_set_fill(d.input, {1, 0, 0, 1})
	input_focus(d.input, true)
	testing.expect_value(t, input_text(d.input), "")
	container_set_color(d.container, {1, 0, 0, 1})
	container_set_size(d.container, 10, 10)
	w, h := layout_size(d.layout)
	testing.expect_value(t, w, 0)
	testing.expect_value(t, h, 0)
	canvas_redraw(d.canvas)
	canvas_set_cursor(d.canvas, .Click)
	canvas_focus(d.canvas)
	testing.expect_value(t, canvas_scroll_source(d.canvas), Scroll_Source{})
	image_set_bitmap(d.image, nil)
	progress_set_value(d.progress, 0.5)
	list_reload(d.list)
	testing.expect_value(t, list_cells_created(d.list), 0)
	stack_place(d.stack, d.button, {})
	scaffold_set_tab(d.scaffold, 1)
	scaffold_open_drawer(d.scaffold)
	scaffold_close_drawer(d.scaffold)
	scaffold_set_drawer_hidden(d.scaffold, true)
	scaffold_show_snackbar(d.scaffold, {message = "x"})
	scaffold_hide_snackbar(d.scaffold)
	views := [?]View{view(d.label), view(d.button), view(d.input), view(d.container), view(d.layout),
		view(d.canvas), view(d.image), view(d.progress), view(d.list), view(d.stack), view(d.scaffold), view(d.column)}
	for v, i in views do testing.expectf(t, v == nil, "view %d of a dead handle is not nil", i)
	view_set_hidden(d.column, true)
	view_set_hidden(d.label, true)
	view_set_hidden(d.scaffold, true)
	view_set_auto(d.column, "Dead", tooltip = "x")
	page_set_title(d.page, "x")
	page_set_actions(d.page, {{title = "A"}})
	page_set_bar_leading(d.page, d.column)
	page_set_bar_leading(d.page)
	page_set_bar_trailing(d.page, d.label)
	page_set_bar_trailing(d.page)
	page_set_bar_hidden(d.page, true)
}

@(private = "file")
push_dead_page :: proc(d: ^Dead_Page) {
	callback_enter()
	push({title = "B", build = dead_page_build, user = d})
	callback_exit()
}

@(private = "file")
pop_now :: proc() {
	callback_enter()
	pop()
	callback_exit() // a scope retired inside the callback is destroyed here
}

@(test)
test_dead_handles_do_nothing :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	d: Dead_Page
	push_dead_page(&d)
	pop_now()
	mock_log_clear()
	dead_page_poke(t, &d)
	expect_log(t)
}

// The case an address check misses: the same page pushed again reuses the slots (and the memory),
// and the old handles must leave the new page's widgets alone.
@(test)
test_old_handles_spare_the_new_page :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	old, now: Dead_Page
	push_dead_page(&old)
	pop_now()
	push_dead_page(&now)
	for i in ([?]u32{old.label.index, old.page.index}) {
		slot := g_slots[i]
		testing.expect(t, slot.ptr != nil && slot.gen > 1, "the old slots hold the new page's handles")
	}
	mock_log_clear()
	dead_page_poke(t, &old)
	expect_log(t)
	testing.expect_value(t, state(now.label).label.text, "a")
	testing.expect_value(t, state(now.page).page.title, "B")
	label_set_text(now.label, "new")
	expect_log(t, "label_set_text new")
	mock_log_clear()
}

// GTK's and iOS's slide: a popped page's scope lives on until the platform lets go of its views,
// and its handles may still be set meanwhile.
@(test)
test_detached_handles_still_set :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.retire = .Later
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	d: Dead_Page
	push_dead_page(&d)
	pop_now()
	mock_log_clear()
	label_set_text(d.label, "sliding")
	expect_log(t, "label_set_text sliding")
	mock_log_clear()
	mock_retire_parked()
	mock_log_clear()
	label_set_text(d.label, "gone")
	expect_log(t)
}

// A closed dialog's handle and the widgets its build made die with it.
@(test)
test_dead_dialog_handles_do_nothing :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	@(static) label: Label_Handle
	label = {}
	callback_enter()
	h := dialog_show({title = "D", build = proc(_: rawptr, _: Dialog_Handle) -> View {
		label = label_create({text = "in the dialog"})
		return view(label)
	}})
	callback_exit()
	testing.expect(t, label != {})
	callback_enter()
	dialog_close(h)
	callback_exit()
	mock_log_clear()
	callback_enter()
	dialog_close(h)
	label_set_text(label, "x")
	testing.expect_value(t, view(label), nil)
	callback_exit()
	expect_log(t)
}

@(test)
test_zero_handle_does_nothing :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	label_set_text({}, "x")
	page_set_title({}, "x")
	dialog_close({})
	testing.expect_value(t, view(Label_Handle{}), nil)
	_, ok := handle_get(Label_Handle{}, "test", {})
	testing.expect(t, !ok)
	_, ok = handle_get(Label_Handle{index = 1 << 20, gen = 1}, "test", {}) // past the table
	testing.expect(t, !ok)
	expect_log(t)
}

// A generation never wraps to 0, the zero handle's.
@(test)
test_generation_skips_zero :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	x: int
	id := handle_make(&x, int, {})
	g_slots[id.index].gen = max(u32)
	slot_release(id.index)
	testing.expect_value(t, g_slots[id.index].gen, 1)
	again := handle_make(&x, int, {})
	testing.expect_value(t, again, Slot_Id{id.index, 1})
	slot_release(again.index)
}

@(test)
test_list_cells_created :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	l := list_create({count = proc(_: rawptr) -> int { return 0 }, item = proc(_: rawptr, _: int) -> Item { return {} }})
	callback_exit()
	state(l).cells_created = 3 // what a backend counts
	testing.expect_value(t, list_cells_created(l), 3)
	mock_log_clear()
}

// What the app reads instead of a state's fields: the page title, the SnackBar showing and the
// canvas a Painter draws.
@(test)
test_handle_readers :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	testing.expect_value(t, page_title(root.handle), "Root")
	d: Dead_Page
	push_dead_page(&d)

	n1 := scaffold_show_snackbar(d.scaffold, {message = "one"})
	testing.expect(t, n1 > 0)
	testing.expect_value(t, scaffold_snackbar_shown(d.scaffold), n1)
	n2 := scaffold_show_snackbar(d.scaffold, {message = "two"})
	testing.expect_value(t, n2, n1 + 1)
	testing.expect_value(t, scaffold_snackbar_shown(d.scaffold), n2)
	scaffold_hide_snackbar(d.scaffold)
	testing.expect_value(t, scaffold_snackbar_shown(d.scaffold), 0)

	@(static) drawn: Canvas_Handle
	drawn = {}
	callback_enter()
	c := canvas_create({on_draw = proc(_: rawptr, p: ^Painter, _, _: f64) { drawn = p.canvas }})
	callback_exit()
	canvas_draw_notify(state(c), nil, 10, 10)
	testing.expect_value(t, drawn, c)

	pop_now()
	testing.expect_value(t, page_title(d.page), "")
	testing.expect_value(t, scaffold_show_snackbar(d.scaffold, {message = "late"}), 0)
	testing.expect_value(t, scaffold_snackbar_shown(d.scaffold), 0)
	mock_log_clear()
}

// Row / Column are handles too: a kept one hides, sits in the bar or is tagged while its page lives,
// and does nothing once the page is gone (the case a plain View could not catch).
@(test)
test_flex_handles :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	d: Dead_Page
	push_dead_page(&d)
	@(static) row: Flex_Handle
	row = {}
	callback_enter()
	row = row_create({{view(label_create({text = "r"})), 0}}, 4)
	st := stack_create({{view = view(row)}})
	callback_exit()
	testing.expect(t, view(row) != nil)
	testing.expect(t, view(d.column) != nil)
	mock_log_clear()
	callback_enter()
	view_set_hidden(row, true)
	view_set_hidden(row, false)
	page_set_bar_leading(d.page, row)
	page_set_bar_leading(d.page)
	page_set_bar_trailing(d.page, row)
	page_set_bar_trailing(d.page)
	page_set_bar_leading(d.page, row)
	page_set_bar_leading(d.page, Flex_Handle{}) // the zero handle removes it too
	page_set_bar_trailing(d.page, row)
	page_set_bar_trailing(d.page, Flex_Handle{})
	stack_place(st, row, {h = .End})
	view_set_auto(row, "Row", tooltip = "r")
	callback_exit()
	expect_log(t, "hide flex", "show flex", "nav_leading_changed B flex", "nav_leading_changed B none",
		"nav_trailing_changed B flex", "nav_trailing_changed B none", "nav_leading_changed B flex", "nav_leading_changed B none",
		"nav_trailing_changed B flex", "nav_trailing_changed B none", "overlay_place flex bottom 0", "view_set_tooltip flex r")
	pop_now()
	mock_log_clear()
	callback_enter()
	view_set_hidden(row, true)
	view_set_auto(row, "Row", tooltip = "r")
	page_set_bar_leading(d.page, row)
	page_set_bar_leading(root.handle, row) // a live page keeps its bar for a dead widget
	page_set_bar_trailing(root.handle, row)
	callback_exit()
	testing.expect_value(t, view(row), nil)
	expect_log(t)
}

// A Widget is any widget's handle, so different kinds share one collection; it dies with the widget.
@(test)
test_widget_handles :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	d: Dead_Page
	push_dead_page(&d)
	ws := [?]Widget{widget(d.label), widget(d.column), widget(d.scaffold)}
	testing.expect_value(t, view(ws[0]), view(d.label))
	testing.expect_value(t, view(ws[1]), view(d.column))
	testing.expect_value(t, widget(d.label), ws[0]) // the same widget, the same value
	mock_log_clear()
	callback_enter()
	for w in ws do view_set_hidden(w, true)
	page_set_bar_leading(d.page, ws[0])
	page_set_bar_leading(d.page, Widget{})
	page_set_bar_trailing(d.page, ws[0])
	stack_place(d.stack, widget(d.button), {})
	view_set_auto(ws[0], "Thing", tooltip = "Help")
	callback_exit()
	expect_log(t, "hide label a", "hide flex", "hide overlay", "nav_leading_changed B label a", "nav_leading_changed B none",
		"nav_trailing_changed B label a", "overlay_place button b bottom 0", "view_set_tooltip label Help")

	pop_now()
	testing.expect_value(t, widget(d.label), Widget{}) // a dead handle gives the zero widget
	push_dead_page(&d) // the new page takes the slots again
	mock_log_clear()
	callback_enter()
	for w in ws do view_set_hidden(w, true)
	page_set_bar_leading(d.page, ws[0])
	stack_place(d.stack, ws[0], {})
	view_set_auto(ws[0], "Thing", tooltip = "Help")
	callback_exit()
	for w in ws do testing.expect_value(t, view(w), nil)
	expect_log(t)
	pop_now()
	mock_log_clear()
}

// A bar takes only its own page's widgets: another page's or a dialog's would leave it a freed view
// once that scope dies, as would the page's own after it left the stack (on_pop).
@(test)
test_bar_view_must_be_the_pages :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	d: Dead_Page
	push_dead_page(&d)
	md := Mock_Dialog{name = "D", build = true}
	callback_enter()
	mock_show(&md)
	callback_exit()
	mock_log_clear()
	callback_enter()
	page_set_bar_leading(root.handle, d.label)
	page_set_bar_trailing(root.handle, widget(d.column))
	page_set_bar_leading(d.page, md.built)
	page_set_bar_trailing(d.page, md.built)
	callback_exit()
	expect_log(t)
	testing.expect(t, state(root.handle).bar_leading == nil && state(root.handle).bar_trailing == nil)
	callback_enter()
	page_set_bar_leading(d.page, d.label) // its own still goes in
	callback_exit()
	expect_log(t, "nav_leading_changed B label a")
	mock_log_clear()

	@(static) own: struct {
		page:  Page_Handle,
		label: Label_Handle,
	}
	own = {}
	callback_enter()
	push({title = "C", build = proc(_: rawptr, page: Page_Handle) -> View {
			own.page, own.label = page, label_create({text = "c"})
			return view(own.label)
		}, on_pop = proc(_: rawptr) {
			page_set_bar_leading(own.page, own.label)
			page_set_bar_trailing(own.page, widget(own.label))
			p := state(own.page)
			mock_require(p.bar_leading == nil && p.bar_trailing == nil, "a popped page's bar takes no view")
		}})
	callback_exit()
	mock_log_clear()
	pop_now()
	expect_log(t, "nav_pop C -> B", "nav_release C", "dialog_set_hidden D false", "release label c")
	mock_log_clear()
}
