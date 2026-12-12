#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:testing"

@(private = "file")
Scroll_Page :: struct {
	scroll:     Scroll_Handle,
	rows:       [10]Label_Handle,
	max_height: f64,
	flex:       int, // the Scroll's in the page's Column
}

// A Column of a header and a Scroll of ten 20-point rows.
@(private = "file")
scroll_page :: proc(p: ^Scroll_Page) -> Page {
	return {title = "S", user = p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Scroll_Page)(user)
		rows: [10]Flex_Child
		for &r, i in rows {
			p.rows[i] = label_create({text = fmt.tprintf("r%d", i)})
			r = {view(p.rows[i]), 0}
		}
		p.scroll = scroll_create({child = view(column_create(rows[:])), max_height = p.max_height})
		return view(column_create({{view(label_create({text = "Head"})), 0}, {view(p.scroll), p.flex}}))
	}}
}

// The child is laid out at its own height in the content, whatever the viewport; the backend hears
// the content size once, again only when it changes.
@(test)
test_scroll_lays_out_child_at_its_height :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Scroll_Page{flex = 1}
	run(scroll_page(&p))
	mock_log_clear()
	mock_page_size(400, 100)
	expect_log(t, "place flex 0 0 400 100", "place label Head 0 0 400 20", "place scroll 0 20 400 80",
		"scroll_content 400 200 in 400 80", "place flex 0 0 400 200",
		"place label r0 0 0 400 20", "place label r1 0 20 400 20", "place label r2 0 40 400 20", "place label r3 0 60 400 20",
		"place label r4 0 80 400 20", "place label r5 0 100 400 20", "place label r6 0 120 400 20", "place label r7 0 140 400 20",
		"place label r8 0 160 400 20", "place label r9 0 180 400 20")
	mock_page_size(400, 100)
	expect_log(t)

	// A taller viewport: the content stays; a hidden row shrinks it.
	mock_page_size(400, 300)
	expect_log(t, "place flex 0 0 400 300", "place scroll 0 20 400 280", "scroll_content 400 200 in 400 280")
	callback_enter()
	view_set_hidden(p.rows[0], true)
	callback_exit()
	expect_log(t, "hide label r0", "scroll_content 400 180 in 400 280", "place flex 0 0 400 180",
		"place label r1 0 0 400 20", "place label r2 0 20 400 20", "place label r3 0 40 400 20", "place label r4 0 60 400 20",
		"place label r5 0 80 400 20", "place label r6 0 100 400 20", "place label r7 0 120 400 20", "place label r8 0 140 400 20",
		"place label r9 0 160 400 20")
}

// Where the platform shows a classic scroll bar, only an overflowing child is laid out narrower.
@(test)
test_scroll_classic_bar_narrows_overflowing_child :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.scroll_bar = 15
	p := Scroll_Page{flex = 1}
	run(scroll_page(&p))
	mock_log_clear()
	mock_page_size(400, 300) // fits
	testing.expect_value(t, state(p.scroll).content, [2]f64{400, 200})
	mock_page_size(400, 100) // overflows
	testing.expect_value(t, state(p.scroll).content, [2]f64{385, 200})
	testing.expect_value(t, state(p.rows[9]).root != nil, true)
	testing.expect_value(t, g_nodes[state(p.rows[9]).root].rect, Rect{0, 180, 385, 20})
}

// The natural height is the child's, at most max_height: a flex 0 Scroll in a Column hugs it.
@(test)
test_scroll_natural_height_and_max :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Scroll_Page{max_height = 50}
	run(scroll_page(&p))
	mock_log_clear()
	mock_page_size(400, 600)
	n := g_nodes[state(p.scroll).root]
	testing.expect_value(t, n.rect, Rect{0, 20, 400, 50})
	testing.expect_value(t, node_natural(n), [2]f64{16, 50})
	testing.expect_value(t, node_height_for(n, 400), 50)
	testing.expect_value(t, state(p.scroll).content, [2]f64{400, 200})

	p2 := Scroll_Page{max_height = 500}
	push(scroll_page(&p2))
	mock_page_size(400, 600)
	testing.expect_value(t, g_nodes[state(p2.scroll).root].rect, Rect{0, 20, 400, 200})
}

// scroll_to clamps to the content; before the first layout it waits for it.
@(test)
test_scroll_to :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Scroll_Page{flex = 1}
	run(scroll_page(&p))
	scroll_to(p.scroll, 70)
	mock_log_clear()
	mock_page_size(400, 100)
	testing.expect_value(t, mock.log[1], "place label Head 0 0 400 20")
	testing.expect_value(t, mock.log[3], "scroll_content 400 200 in 400 80")
	testing.expect_value(t, mock.log[4], "scroll_to 70")
	testing.expect_value(t, scroll_offset(p.scroll), 70)

	mock_log_clear()
	scroll_to(p.scroll, 1000)
	expect_log(t, "scroll_to 120")
	scroll_to(p.scroll, -5)
	expect_log(t, "scroll_to 0")

	// In a callback that grows the content, it clamps to the content after the layout.
	callback_enter()
	view_set_hidden(p.rows[9], true)
	callback_exit()
	mock_log_clear()
	callback_enter()
	view_set_hidden(p.rows[9], false)
	scroll_to(p.scroll, 1000)
	callback_exit()
	testing.expect_value(t, mock.log[1], "scroll_content 400 200 in 400 80")
	testing.expect_value(t, mock.log[2], "scroll_to 120")
}

// A tap inside a Scroll reaches the tap row around it.
@(test)
test_tester_tap_through_scroll :: proc(t: ^testing.T) {
	tapped: int
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "T", user = &tapped, build = proc(user: rawptr, _: Page_Handle) -> View {
		return view(container_create({user = user, on_tap = proc(user: rawptr) { (^int)(user)^ += 1 },
			child = view(scroll_create({child = view(label_create({text = "inside"}))}))}))
	}})
	testing.expect(t, tester_tap(w, find_text("inside")))
	testing.expect_value(t, tapped, 1)
}

// The wheel over a canvas with on_pointer but no on_scroll scrolls the Scroll around it.
@(test)
test_tester_wheel_through_canvas :: proc(t: ^testing.T) {
	s: Scroll_Handle
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "T", user = &s, build = proc(user: rawptr, _: Page_Handle) -> View {
		c := canvas_create({on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {}, on_pointer = proc(_: rawptr, _: Pointer, _, _: f64) {}})
		(^Scroll_Handle)(user)^ = scroll_create({child = view(container_create({child = view(c), height = 5000}))})
		return view((^Scroll_Handle)(user)^)
	}})
	testing.expect(t, tester_scroll(w, find_type("SingleChildScrollView"), 0, 50))
	testing.expect_value(t, scroll_offset(s), 50)
}

// A handle kept past its page does nothing.
@(test)
test_scroll_dead_handle :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "Root", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "root"})) }})
	p := Scroll_Page{flex = 1}
	push(scroll_page(&p))
	mock_page_size(400, 100)
	pop()
	mock_log_clear()
	scroll_to(p.scroll, 10)
	testing.expect_value(t, scroll_offset(p.scroll), 0)
	testing.expect(t, view(p.scroll) == nil)
	expect_log(t)
}

// The tester: a Scroll is a Scrollable; a drag and the wheel move its content, and
// tester_scroll_until brings a row below the fold to where a tap reaches it.
@(test)
test_tester_scroll_view :: proc(t: ^testing.T) {
	Tap_Page :: struct {
		scroll: Scroll_Handle,
		tapped: int,
	}
	p: Tap_Page
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "T", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Tap_Page)(user)
		rows: [30]Flex_Child
		for &r, i in rows {
			r = {view(container_create({
				child = view(label_create({text = fmt.tprintf("row %d", i)})), height = 50, user = p,
				on_tap = proc(user: rawptr) { (^Tap_Page)(user).tapped += 1 },
			})), 0}
		}
		p.scroll = scroll_create({child = view(column_create(rows[:]))})
		return view(column_create({{view(label_create({text = "Head"})), 0}, {view(p.scroll), 1}}))
	}})
	list := find_type("SingleChildScrollView")
	e, ok := tester_element(w, list)
	testing.expect(t, ok)
	testing.expect_value(t, e.kind, Auto_Kind.Scrollable)
	testing.expect_value(t, e.scroll.before, 0)
	testing.expect(t, e.scroll.after > 0)
	testing.expect_value(t, tester_count(w, find_hit(find_text("row 29"))), 0)

	testing.expect(t, tester_drag(w, list, 0, -100))
	testing.expect_value(t, scroll_offset(p.scroll), 100)
	testing.expect(t, tester_scroll(w, list, 0, 50))
	testing.expect_value(t, scroll_offset(p.scroll), 150)

	testing.expect(t, tester_scroll_until(w, find_text("row 29"), list))
	testing.expect(t, tester_tap(w, find_text("row 29")))
	testing.expect_value(t, p.tapped, 1)
	testing.expect(t, tester_drag(w, list, 0, -2000)) // clamped at the end
	e, _ = tester_element(w, list)
	testing.expect_value(t, e.scroll.after, 0)
	testing.expect_value(t, e.scroll.before, 30 * 50 - e.rect[3])

	scroll_to(p.scroll, 0)
	tester_pump(w, 0)
	testing.expect_value(t, tester_count(w, find_hit(find_text("row 0"))), 1)
	testing.expect_value(t, tester_count(w, find_hit(find_text("row 29"))), 0)
}
