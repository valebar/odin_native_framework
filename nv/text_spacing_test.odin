#+build-project-name nv
#+build !js
package nv

// Letter spacing and line height in Text_Style (gaps plan, step 8).

import "core:slice"
import "core:testing"

@(test)
test_text_style_merge_spacing :: proc(t: ^testing.T) {
	base := Text_Style{size = 10, letter_spacing = 1.5, line_height = 1.4}
	m := text_style_merge({}, base)
	testing.expect_value(t, m.letter_spacing, 1.5)
	testing.expect_value(t, m.line_height, 1.4)
	m = text_style_merge({letter_spacing = -0.5, line_height = 2}, base)
	testing.expect_value(t, m.letter_spacing, -0.5)
	testing.expect_value(t, m.line_height, 2)
	testing.expect_value(t, text_style_merge({line_height = -1}, base).line_height, 1.4) // not positive: unset
	u := text_style_unspaced(m)
	testing.expect(t, u.letter_spacing == 0 && u.line_height == 0 && u.size == 10)
}

// The box is line_height × size; the ascent keeps its share of it.
@(test)
test_text_line_box :: proc(t: ^testing.T) {
	b, h := text_line_box(8, 2, {size = 10})
	testing.expect_value(t, [2]f64{b, h}, [2]f64{8, 10})
	b, h = text_line_box(8, 2, {size = 10, line_height = 1.5})
	testing.expect_value(t, [2]f64{b, h}, [2]f64{12, 15})
	b, h = text_line_box(9, 3, {size = 10, line_height = 0.6})
	testing.expect_value(t, [2]f64{b, h}, [2]f64{4.5, 6})
	b, h = text_line_box(0, 0, {size = 10, line_height = 2}) // no metrics: nothing to scale
	testing.expect_value(t, [2]f64{b, h}, [2]f64{0, 0})
}

// measure_text and text_size take both fields, over the theme's body style; the spacing counts
// characters, not bytes.
@(test)
test_text_spacing_metrics :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	theme_set({body = {size = 10, letter_spacing = 1, line_height = 2}})
	Drawn :: struct { canvas: Canvas_Handle, plain, own: [2]f64 }
	d: Drawn
	run({title = "T", user = &d, build = proc(user: rawptr, _: Page_Handle) -> View {
		d := (^Drawn)(user)
		d.canvas = canvas_create({user = d, on_draw = proc(user: rawptr, p: ^Painter, _, _: f64) {
			d := (^Drawn)(user)
			d.plain.x, d.plain.y = measure_text(p, "Héllo")
			d.own.x, d.own.y = measure_text(p, "Héllo", {letter_spacing = -0.5, line_height = 1.2})
		}})
		return view(d.canvas)
	}})
	h, _ := handle_get(d.canvas, "test", #location())
	canvas_draw_notify(h, nil, 100, 100)
	testing.expect_value(t, d.plain, [2]f64{6 * 8 + 5, 20})
	testing.expect_value(t, d.own, [2]f64{6 * 8 - 2.5, 12})
	w, ht := text_size("Héllo")
	testing.expect_value(t, [2]f64{w, ht}, d.plain)
}

@(private = "file")
Spaced_Page :: struct {
	label:  Label_Handle,
	button: Button_Handle,
	input:  Input_Handle,
	toggle: Toggle_Handle,
	sel:    Select_Handle,
	list:   List_Handle,
}

// A theme's spacing reaches labels (and dialog titles, which are heading labels); buttons, inputs,
// controls, list rows and the bar title drop it.
@(test)
test_text_spacing_only_labels :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	theme_set({body = {letter_spacing = 2, line_height = 1.5}, heading = {size = 20, letter_spacing = 1}})
	sp: Spaced_Page
	run({title = "T", user = &sp, build = proc(user: rawptr, _: Page_Handle) -> View {
		sp := (^Spaced_Page)(user)
		sp.label = label_create({text = "L"})
		sp.button = button_create({title = "B"})
		sp.input = input_create({})
		sp.toggle = toggle_create({label = "T"})
		sp.sel = select_create({options = {"a"}})
		sp.list = list_create({title_style = {letter_spacing = 3, line_height = 2}})
		return view(column_create({{view(sp.label), 0}, {view(sp.button), 0}, {view(sp.input), 0}, {view(sp.toggle), 0}, {view(sp.sel), 0}, {view(sp.list), 1}}))
	}})
	l, _ := handle_get(sp.label, "test", #location())
	testing.expect(t, l.label.style.letter_spacing == 2 && l.label.style.line_height == 1.5)
	b, _ := handle_get(sp.button, "test", #location())
	i, _ := handle_get(sp.input, "test", #location())
	tg, _ := handle_get(sp.toggle, "test", #location())
	s, _ := handle_get(sp.sel, "test", #location())
	li, _ := handle_get(sp.list, "test", #location())
	for st in ([]Text_Style{b.button.style, i.input.style, tg.toggle.style, s.select.style, li.list.title_style, theme_bar_title()}) {
		testing.expect(t, st.letter_spacing == 0 && st.line_height == 0)
	}
}

// The mock's labels measure with the spacing and the line height: 4 characters 10 wide, a line 30
// high; a wrapping one breaks 10 characters a line at 100.
@(test)
test_label_spacing_measure :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "P", build = proc(_: rawptr, _: Page_Handle) -> View {
		style := Text_Style{size = 20, letter_spacing = 2, line_height = 1.5}
		return view(column_create({
			{view(row_create({{view(label_create({text = "abcd", style = style})), 0}, {view(container_create({})), 1}})), 0},
			{view(label_create({text = TWENTY_FIVE, wrap = true, style = style})), 0},
			{view(container_create({})), 1},
		}))
	}})
	mock_log_clear()
	mock_page_size(100, 300)
	expect_log(t, "place flex 0 0 100 300", "place flex 0 0 100 30", "place label abcd 0 0 40 30", "place container 40 0 60 30", "place label " + TWENTY_FIVE + " 0 30 100 90", "place container 0 120 100 180")
}

// The tester's too, from the theme's body style.
@(test)
test_tester_label_spacing :: proc(t: ^testing.T) {
	w := tester_begin(t)
	theme_set({body = {letter_spacing = 2, line_height = 2}})
	tester_run(w, {title = "W", build = proc(_: rawptr, _: Page_Handle) -> View {
		r := row_create({{view(label_create({text = "ab\ncd"})), 0}, {view(container_create({})), 1}})
		return view(column_create({{view(r), 0}, {view(container_create({})), 1}}))
	}})
	l, _ := tester_element(w, find_text("ab\ncd"))
	testing.expect_value(t, [2]f64{l.rect[2], l.rect[3]}, [2]f64{20, 64}) // 2 × 10 wide, 2 lines of 2 × 16
	tester_end(w)
}

// Ten px a byte.
@(private = "file")
fit_ten :: proc(_: rawptr, s: string, width: f64) -> int {
	return min(len(s), int(width / 10))
}

@(test)
test_text_break_lines :: proc(t: ^testing.T) {
	expect_lines :: proc(t: ^testing.T, text: string, width: f64, want: []string, loc := #caller_location) {
		got := text_break_lines(text, width, nil, fit_ten)
		testing.expectf(t, slice.equal(got, want), "%q at %v: %q, want %q", text, width, got, want, loc = loc)
	}
	expect_lines(t, "abc def", 100, {"abc def"})
	expect_lines(t, "abc def ghi", 70, {"abc def", "ghi"}) // a space right at the edge
	expect_lines(t, "abc def ghi", 60, {"abc", "def", "ghi"})
	expect_lines(t, "abcdefgh ij", 50, {"abcde", "fgh", "ij"}) // a word wider than the line
	expect_lines(t, "ab\n\ncd  ef", 40, {"ab", "", "cd", "ef"})
	expect_lines(t, "é", 0, {"é"}) // one character at least
	expect_lines(t, "", 50, {""})
	free_all(context.temp_allocator)
}
