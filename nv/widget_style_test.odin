#+build-project-name nv
#+build !js
package nv

// Step 2 of the native widgets plan: wrapping labels, button kinds and the enabled state, dialog
// button kinds. The mock wraps 8-point characters at the width it gets, 20 per line.

import "core:testing"

TWENTY_FIVE :: "0123456789012345678901234"

// A wrapping label in a 100-wide Column is as tall as its lines at 100 (12 characters a line: 3);
// a plain one stays one line, measured unbounded.
@(test)
test_label_wrap_in_column :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "P", build = proc(_: rawptr, _: Page_Handle) -> View {
		return view(column_create({
			{view(label_create({text = TWENTY_FIVE, wrap = true})), 0},
			{view(label_create({text = "abc"})), 0},
			{view(list_create({})), 1},
		}))
	}})
	mock_log_clear()
	mock_page_size(100, 300)
	expect_log(t, "place flex 0 0 100 300", "place label " + TWENTY_FIVE + " 0 0 100 60", "place label abc 0 60 100 20", "place list 0 80 100 220")
}

@(private = "file")
Wrap_Page :: struct {
	label: Label_Handle,
}

// In a Row's flex child the label wraps at that child's width (100 less the 32-wide button: 8
// characters a line, 4 lines), and the Row is as tall as it in its Column. A new text measures again.
@(test)
test_label_wrap_in_row_and_remeasure :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Wrap_Page
	run({title = "P", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Wrap_Page)(user)
		p.label = label_create({text = TWENTY_FIVE, wrap = true})
		row := row_create({{view(p.label), 1}, {view(button_create({title = "OK"})), 0}})
		return view(column_create({{view(row), 0}, {view(list_create({})), 1}}))
	}})
	mock_log_clear()
	mock_page_size(100, 300)
	expect_log(t, "place flex 0 0 100 300", "place flex 0 0 100 80", "place label " + TWENTY_FIVE + " 0 0 68 80",
		"place button OK 68 0 32 80", "place list 0 80 100 220")

	callback_enter()
	label_set_text(p.label, "short")
	callback_exit()
	expect_log(t, "label_set_text short", "place flex 0 0 100 32", "place label short 0 0 68 32", "place button OK 68 0 32 32", "place list 0 32 100 268")
}

// A dialog's body is as tall as its content at the card's width (320 less 2 × 16 padding: 36
// characters a line); a Stack layer that sizes itself too, at its width.
@(test)
test_label_wrap_in_dialog_and_stack :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	mock_page_size(400, 600)
	callback_enter()
	long := label_create({text = TWENTY_FIVE + TWENTY_FIVE, wrap = true}) // 50: 2 lines
	d := dialog_show({content = view(long)})
	callback_exit()
	testing.expect_value(t, g_nodes[view(long)].rect, Rect{0, 0, 288, 40})
	testing.expect_value(t, g_nodes[state(d).body].rect.h, 72)
	dialog_close(d)

	callback_enter()
	layer := label_create({text = TWENTY_FIVE, wrap = true})
	s := stack_create({{view = view(container_create({})), h = .Fill, v = .Fill}, {view = view(layer), h = .Fill, v = .Start, margin = {0, 0, 0, 0}}})
	o := node_of(view(s))
	node_place(o, {0, 0, 100, 200})
	callback_exit()
	testing.expect_value(t, g_nodes[view(layer)].rect, Rect{0, 0, 100, 60})
}

@(private = "file")
Clicks :: struct {
	n: int,
}

// A disabled button tells the backend and calls no on_click; enabled again it does.
@(test)
test_button_enabled :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	c: Clicks
	callback_enter()
	b := button_create({title = "Go", user = &c, on_click = proc(user: rawptr) { (^Clicks)(user).n += 1 }})
	callback_exit()
	mock_log_clear()

	button_set_enabled(b, false)
	button_set_enabled(b, false) // no change: no call
	expect_log(t, "button_set_enabled Go false")
	button_notify(state(b))
	testing.expect_value(t, c.n, 0)

	button_set_enabled(b, true)
	expect_log(t, "button_set_enabled Go true")
	button_notify(state(b))
	testing.expect_value(t, c.n, 1)
}

// An Icon button reaches the backend as one and reports IconButton; a colour change keeps the
// layout, and the same colour again calls nothing.
@(test)
test_icon_button_color :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	mock_log_clear()
	callback_enter()
	b := button_create({title = "", kind = .Icon})
	callback_exit()
	expect_log(t, "button_init  Icon [0, 0, 0, 0] None")
	testing.expect_value(t, button_auto_type(.Icon), "IconButton")

	orange := Color{1, 0.5, 0.25, 1}
	button_set_color(b, orange)
	button_set_color(b, orange)
	expect_log(t, "button_set_color  [1, 0.5, 0.25, 1]")
	testing.expect_value(t, state(b).button.color, orange)
	testing.expect(t, !g_layout_dirty, "a colour keeps the size")
}

// The kind, colour and icon reach the backend; a dialog's buttons get theirs.
@(test)
test_button_kinds_and_dialog_buttons :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	mock_log_clear()
	callback_enter()
	button_create({title = "Save", kind = .Filled, icon = .Done})
	callback_exit()
	expect_log(t, "button_init Save Filled [0, 0, 0, 0] Done")

	red := Color{1, 0, 0, 1}
	md := Mock_Dialog{name = "Delete?", buttons = {{title = "Cancel", kind = .Text}, {title = "Delete", kind = .Text, color = red}}}
	callback_enter()
	mock_show(&md)
	callback_exit()
	h := state(md.handle)
	testing.expect_value(t, h.buttons[0].handle.button.kind, Button_Kind.Text)
	testing.expect_value(t, h.buttons[1].handle.button.color, red)
	dialog_close(md.handle)
}

// The tester: a disabled button's tap does nothing and its element says so; a wrapping label's
// frame is its lines' height, and the layout check finds nothing cut.
@(test)
test_tester_button_enabled_and_wrap :: proc(t: ^testing.T) {
	@(static) c: Clicks
	@(static) b: Button_Handle
	c = {}
	w := tester_begin(t)
	tester_run(w, {title = "W", build = proc(_: rawptr, _: Page_Handle) -> View {
		b = button_create({title = "Go", kind = .Outlined, on_click = proc(_: rawptr) { c.n += 1 }})
		l := label_create({text = TWENTY_FIVE + TWENTY_FIVE + TWENTY_FIVE + TWENTY_FIVE, wrap = true, align = .Center})
		return view(column_create({{view(b), 0}, {view(l), 0}, {view(container_create({})), 1}}))
	}})
	button_set_enabled(b, false)
	e, _ := tester_element(w, find_text("Go"))
	testing.expect(t, e.disabled)
	testing.expect_value(t, e.type, "OutlinedButton")
	testing.expect(t, !tester_tap(w, find_text("Go")), "a disabled button takes no tap")
	testing.expect_value(t, c.n, 0)
	button_set_enabled(b, true)
	testing.expect(t, tester_tap(w, find_type("OutlinedButton")))
	testing.expect_value(t, c.n, 1)

	l, _ := tester_element(w, find_at(find_kind(.Label), -1)) // after the bar's title
	testing.expect_value(t, l.rect[3], 40) // 100 characters at 400 points: 2 lines
	tester_end(w)
}

// text_size gives what measure_text gives inside a draw, the theme's body size by default.
@(test)
test_text_size :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	theme_set({body = {size = 13}})
	Drawn :: struct { canvas: Canvas_Handle, size: [2]f64 }
	d: Drawn
	run({title = "T", user = &d, build = proc(user: rawptr, _: Page_Handle) -> View {
		d := (^Drawn)(user)
		d.canvas = canvas_create({user = d, on_draw = proc(user: rawptr, p: ^Painter, _, _: f64) {
			d := (^Drawn)(user)
			d.size.x, d.size.y = measure_text(p, "Hello", {size = 20})
		}})
		return view(d.canvas)
	}})
	h, _ := handle_get(d.canvas, "test", #location())
	canvas_draw_notify(h, nil, 100, 100)
	w, ht := text_size("Hello", {size = 20})
	testing.expect_value(t, [2]f64{w, ht}, d.size)
	testing.expect_value(t, d.size, [2]f64{40, 20})
	_, ht = text_size("Hi")
	testing.expect_value(t, ht, 13)
}
