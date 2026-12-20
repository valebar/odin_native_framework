#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:testing"

@(private = "file")
List_Page :: struct {
	list:     View_List_Handle,
	count:    int,
	estimate: f64,
	every:    int, // a header every this many rows; 0: none
	builds:   int,
	labels:   [128]Label_Handle, // each row's last build
	scrolled: int,
	tapped:   int,
	hdrags:   [dynamic]string,
	barrier:  bool,
}

// A View_List filling the page, of `count` label rows (mock: 20 points each).
@(private = "file")
list_page :: proc(p: ^List_Page) -> Page {
	return {title = "L", user = p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^List_Page)(user)
		p.list = view_list_create({
			user = p,
			estimate = p.estimate,
			count = proc(user: rawptr) -> int { return (^List_Page)(user).count },
			build = proc(user: rawptr, index: int) -> View {
				p := (^List_Page)(user)
				p.builds += 1
				l := label_create({text = fmt.tprintf("r%d", index)})
				p.labels[index] = l
				return view(container_create({child = view(l), user = p, on_tap = proc(user: rawptr) { (^List_Page)(user).tapped += 1 }}))
			},
			sticky = p.every > 0 ? proc(user: rawptr, index: int) -> bool { return index % (^List_Page)(user).every == 0 } : nil,
			on_scroll = proc(user: rawptr) { (^List_Page)(user).scrolled += 1 },
			hdrag = proc(user: rawptr, x, y, dx: f64, start: bool) -> bool {
				p := (^List_Page)(user)
				append(&p.hdrags, start ? fmt.aprintf("start %v %v", x, y) : fmt.aprintf("move %v", dx))
				return true
			},
			hdrag_end = proc(user: rawptr, cancelled: bool) { append(&(^List_Page)(user).hdrags, fmt.aprintf("end %v", cancelled)) },
			barrier = proc(user: rawptr, x, y: f64) -> bool { return (^List_Page)(user).barrier },
		})
		return view(p.list)
	}}
}

@(private = "file")
list_page_free :: proc(p: ^List_Page) {
	for s in p.hdrags do delete(s)
	delete(p.hdrags)
}

// The built rows' indexes.
@(private = "file")
built :: proc(p: ^List_Page) -> []int {
	h := state(p.list)
	out := make([]int, len(h.rows), context.temp_allocator)
	for r, i in h.rows do out[i] = r.index
	return out
}

// The user scrolls the list to `y` (the mock's offset is the core's).
@(private = "file")
user_scroll :: proc(p: ^List_Page, y: f64) {
	h := state(p.list)
	h.scroll.offset = y
	scroll_scrolled(h.scroll)
}

// Only the rows within LIST_CACHE of the viewport are built; far ones are dropped and freed, and
// rows never built count the first measured rows' average.
@(test)
test_view_list_builds_near_viewport :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := List_Page{count = 100}
	defer list_page_free(&p)
	run(list_page(&p))
	mock_page_size(400, 100)
	b := built(&p)
	testing.expect_value(t, len(b), 18) // tops below 100 + 250
	testing.expect_value(t, b[17], 17)
	_, content := view_list_size(p.list)
	testing.expect_value(t, content, 2000.0)
	first := p.labels[0]

	user_scroll(&p, 1900) // the end
	b = built(&p)
	testing.expect_value(t, b[0], 82) // the first in the window: rows 0..17 lie more than LIST_DROP above it
	testing.expect_value(t, b[len(b) - 1], 99)
	testing.expect(t, state(first) == nil) // dropped: its widgets are freed
	testing.expect_value(t, p.scrolled, 1)
	y, row_h, ok := view_list_row_rect(p.list, 50)
	testing.expect(t, ok)
	testing.expect_value(t, y, 1000.0)
	testing.expect_value(t, row_h, 20.0)
	testing.expect_value(t, view_list_row_at(p.list, 1015), 50)
}

// A scroll the built rows still cover lays nothing out (on_scroll still hears of it); one past
// them builds the row it reaches.
@(test)
test_view_list_scroll_within_rows :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := List_Page{count = 100}
	defer list_page_free(&p)
	run(list_page(&p))
	mock_page_size(400, 100)
	testing.expect_value(t, p.builds, 18) // rows 0..17, the last ending at 360
	dirties :: proc(p: ^List_Page, y: f64) -> bool { // inside a callback: the layout waits for its end
		callback_enter()
		defer callback_exit()
		user_scroll(p, y)
		return g_layout_dirty
	}
	testing.expect(t, !dirties(&p, 5)) // the band ends at 5 + 100 + 250 = 355
	testing.expect_value(t, p.scrolled, 1)
	testing.expect(t, dirties(&p, 20)) // 370: row 18, at 360, is built
	b := built(&p)
	testing.expect_value(t, b[len(b) - 1], 18)
	testing.expect_value(t, p.builds, 19)
	testing.expect_value(t, p.scrolled, 2)
}

// A reload keeps the rows before `keep` as they are and builds the rest anew.
@(test)
test_view_list_reload_keeps :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := List_Page{count = 4}
	defer list_page_free(&p)
	run(list_page(&p))
	mock_page_size(400, 100)
	testing.expect_value(t, p.builds, 4)
	kept, redone := p.labels[1], p.labels[3]

	callback_enter()
	p.count = 6
	view_list_reload(p.list, keep = 3)
	callback_exit()
	testing.expect_value(t, p.builds, 4 + 3) // rows 3, 4, 5
	testing.expect(t, state(kept) != nil && p.labels[1] == kept)
	testing.expect(t, state(redone) == nil)
	_, content := view_list_size(p.list)
	testing.expect_value(t, content, 120.0)

	callback_enter()
	p.count = 2
	view_list_reload(p.list)
	callback_exit()
	testing.expect_value(t, len(built(&p)), 2)
	testing.expect(t, state(kept) == nil)
}

// After a jump, rows above the viewport measured taller than their estimate move the offset by
// the difference: the row at the top stays there.
@(test)
test_view_list_keeps_what_shows :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := List_Page{count = 100, estimate = 10}
	defer list_page_free(&p)
	run(list_page(&p))
	mock_page_size(400, 100)
	_, content := view_list_size(p.list)
	testing.expect_value(t, content, 18 * 20 + 82 * 10.0)

	// Row 42 sits at 600 with rows 18 on counted at 10; rows 17..41 come into the cache above it.
	user_scroll(&p, 600)
	testing.expect_value(t, view_list_offset(p.list), 600.0 + 24 * 10)
	testing.expect_value(t, view_list_row_at(p.list, view_list_offset(p.list)), 42)
}

// The last header above the top is pinned there, pushed up by the next one.
@(test)
test_view_list_pins_header :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := List_Page{count = 100, every = 10}
	defer list_page_free(&p)
	run(list_page(&p))
	mock_page_size(400, 100)
	h := state(p.list)
	testing.expect(t, !h.pin_shown) // the first header shows whole

	user_scroll(&p, 50)
	testing.expect_value(t, h.pinned.index, 0)
	testing.expect(t, h.pin_shown)
	testing.expect_value(t, h.pin_top, 0.0)

	user_scroll(&p, 190) // the next header, at 200, pushes it up
	testing.expect_value(t, h.pinned.index, 0)
	testing.expect_value(t, h.pin_top, -10.0)
	testing.expect_value(t, h.pin_place.height, 10.0)

	user_scroll(&p, 205)
	testing.expect_value(t, h.pinned.index, 10)
	testing.expect_value(t, h.pin_top, 0.0)
}

// A label's runs come before its text, in the automation's text too.
@(test)
test_label_spans_text :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "S", build = proc(_: rawptr, _: Page_Handle) -> View {
		return view(label_create({text = "title", wrap = true, max_lines = 3, spans = {{"Banner: ", {color = {0, 1, 0, 1}}}}}))
	}})
	for w in g_auto.widgets do if w.kind == .Label {
		h := (^Label_State)(w.ptr)
		testing.expect_value(t, label_full_text(h, context.temp_allocator), "Banner: title")
		testing.expect_value(t, h.label.spans[0].style.color, Color{0, 1, 0, 1})
		testing.expect_value(t, h.label.max_lines, 3)
	}
}

// A sideways finger drag over a row is the list's hdrag (no tap); a vertical one scrolls it.
@(test)
test_view_list_hdrag :: proc(t: ^testing.T) {
	w := tester_begin(t)
	defer tester_end(w)
	p := List_Page{count = 50}
	defer list_page_free(&p)
	tester_run(w, list_page(&p))
	testing.expect(t, tester_drag(w, find_text("r2"), -100, 0))
	testing.expect(t, len(p.hdrags) >= 3)
	if len(p.hdrags) >= 3 {
		testing.expect_value(t, p.hdrags[len(p.hdrags) - 1], "end false")
		dx: f64
		for s in p.hdrags[1:len(p.hdrags) - 1] do dx += parse_move(s)
		testing.expect(t, dx < -100 + SCROLL_HDRAG_SLOP && dx > -100) // from the move that took it, as Canvas_List
	}
	testing.expect_value(t, p.tapped, 0)

	for s in p.hdrags do delete(s)
	clear(&p.hdrags)
	testing.expect(t, tester_drag(w, find_text("r2"), 0, -200))
	testing.expect_value(t, len(p.hdrags), 0)
	testing.expect(t, view_list_offset(p.list) > 0)
	testing.expect(t, p.scrolled > 0)

	testing.expect(t, tester_tap(w, find_text("r12")))
	testing.expect_value(t, p.tapped, 1)
	p.barrier = true
	tester_tap(w, find_text("r13"))
	testing.expect_value(t, p.tapped, 1) // swallowed
}

@(private = "file")
parse_move :: proc(s: string) -> f64 {
	v, _ := strconv.parse_f64(s[len("move "):])
	return v
}

// on_width comes before the rows are measured at a new width, and may reload; view_list_built
// tells the rows that live.
@(test)
test_view_list_on_width :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	@(static) widths: [dynamic]f64
	defer delete(widths)
	p := List_Page{count = 30}
	defer list_page_free(&p)
	run({title = "W", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^List_Page)(user)
		p.list = view_list_create({
			user = p,
			count = proc(user: rawptr) -> int { return (^List_Page)(user).count },
			build = proc(user: rawptr, index: int) -> View { return view(label_create({text = fmt.tprintf("r%d", index)})) },
			on_width = proc(user: rawptr, width: f64) {
				p := (^List_Page)(user)
				append(&widths, width)
				p.count = width > 300 ? 30 : 10
				view_list_reload(p.list)
			},
		})
		return view(p.list)
	}})
	mock_page_size(400, 100)
	testing.expect(t, len(widths) >= 1 && widths[len(widths) - 1] == 400 - g_backend.scroll_bar_width())
	testing.expect(t, view_list_built(p.list, 10))
	testing.expect(t, !view_list_built(p.list, 29))
	mock_page_size(200, 100)
	_, content := view_list_size(p.list)
	testing.expect_value(t, content, 200.0)
	testing.expect(t, !view_list_built(p.list, 10))
}

// A new width remeasures the rows: the row at the top stays there, and the rows built stay built
// (the old heights place the build window).
@(test)
test_view_list_width_keeps_top :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	@(static) list: View_List_Handle
	@(static) labels: [300]Label_Handle
	run({title = "W", build = proc(_: rawptr, _: Page_Handle) -> View {
		list = view_list_create({
			estimate = 10,
			count = proc(_: rawptr) -> int { return 300 },
			build = proc(_: rawptr, index: int) -> View {
				n := index % 4 == 0 ? 120 : 40 // at 400: 3 or 1 lines; at 160: 6 or 2
				labels[index] = label_create({text = strings.repeat("x", n, context.temp_allocator), wrap = true})
				return view(labels[index])
			},
		})
		return view(list)
	}})
	mock_page_size(400, 100)
	for y := 200.0; y <= 3000; y += 200 {
		h := state(list)
		h.scroll.offset = y
		scroll_scrolled(h.scroll)
	}
	top := view_list_row_at(list, view_list_offset(list))
	kept := labels[top]
	mock_page_size(160, 100)
	off := view_list_offset(list)
	testing.expect_value(t, view_list_row_at(list, off), top)
	testing.expect(t, state(kept) != nil) // not dropped and built again
	for i in top ..= view_list_row_at(list, off + 99) do testing.expect(t, view_list_built(list, i))
}

// A list that a parent asks its height (a Column's flex 0 child) is measured at the width it is
// placed at, narrower by a classic scroll bar: on_width hears one width.
@(test)
test_view_list_height_for_bar :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.scroll_bar = 10
	@(static) widths: [dynamic]f64
	defer delete(widths)
	run({title = "H", build = proc(_: rawptr, _: Page_Handle) -> View {
		l := view_list_create({
			count = proc(_: rawptr) -> int { return 5 },
			build = proc(_: rawptr, index: int) -> View { return view(label_create({text = fmt.tprintf("r%d", index)})) },
			on_width = proc(_: rawptr, width: f64) { append(&widths, width) },
		})
		return view(column_create({{view(l), 0}}))
	}})
	mock_page_size(400, 300)
	mock_page_size(400, 200)
	testing.expect_value(t, len(widths), 1)
	if len(widths) == 1 do testing.expect_value(t, widths[0], 390.0)
}

// An empty but non-nil spans slice stays the app's: the label keeps none (label_dispose frees its own).
@(test)
test_label_empty_spans :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	@(static) none: [1]Text_Span
	@(static) l: Label_Handle
	run({title = "S", build = proc(_: rawptr, _: Page_Handle) -> View {
		l = label_create({text = "t", spans = none[:0]})
		return view(l)
	}})
	h := state(l)
	testing.expect(t, h != nil && raw_data(h.label.spans) == nil)
}
