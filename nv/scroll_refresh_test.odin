#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:testing"
import "core:time"

@(private = "file") g_now: time.Tick
@(private = "file") fake_clock :: proc() -> time.Tick { return g_now }
@(private = "file") advance :: proc(ms: int) { g_now._nsec += i64(ms) * 1e6 }

@(private = "file")
Refresh_Page :: struct {
	scroll:    Scroll_Handle,
	refreshed: int,
}

// A Scroll of ten 20-point rows with on_refresh under a 20-point header.
@(private = "file")
refresh_page :: proc(p: ^Refresh_Page) -> Page {
	return {title = "R", user = p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Refresh_Page)(user)
		rows: [10]Flex_Child
		for &r, i in rows do r = {view(label_create({text = fmt.tprintf("r%d", i)})), 0}
		p.scroll = scroll_create({child = view(column_create(rows[:])), user = p,
			on_refresh = proc(user: rawptr) { (^Refresh_Page)(user).refreshed += 1 }})
		return view(column_create({{view(label_create({text = "Head"})), 0}, {view(p.scroll), 1}}))
	}}
}

@(private = "file")
pull :: proc(p: ^Refresh_Page, kind: Pointer, dist: f64) {
	h, _ := handle_get(p.scroll, "test", #location())
	scroll_pull_notify(h, kind, dist)
}

@(private = "file")
canvas_hidden :: proc(p: ^Refresh_Page) -> bool {
	h, _ := handle_get(p.scroll, "test", #location())
	return mock_view_of(canvas_view(h.pull_canvas)).hidden
}

// Fires the settling frames 16 ms apart until none is left; how many ran.
@(private = "file")
settle :: proc() -> (frames: int) {
	for len(mock.timers) > 0 && frames < 100 {
		advance(PULL_FRAME_MS)
		mock_fire_timers()
		frames += 1
	}
	return
}

// The indicator is a hidden canvas over the Scroll until a pull from the top shows it; let go past a
// quarter of the viewport it refreshes once, snaps and shrinks away, hidden again.
@(test)
test_scroll_refresh_pull :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_clock = fake_clock
	defer g_clock = nil
	p: Refresh_Page
	run(refresh_page(&p))
	mock_page_size(400, 100) // the viewport: 80
	h, _ := handle_get(p.scroll, "test", #location())
	testing.expect(t, view(p.scroll) == h.outer && h.outer != h.root)
	testing.expect(t, canvas_hidden(&p))
	testing.expect(t, state(h.pull_canvas).canvas.see_through) // Windows: its corners show the Scroll

	mock_log_clear()
	pull(&p, .Move, 0.05) // the box still above the top
	testing.expect(t, canvas_hidden(&p))
	expect_log(t)
	pull(&p, .Move, 10) // pos 0.5: the circle's top 89 * 0.75 - 45, the box 3.5 above it
	testing.expect(t, !canvas_hidden(&p))
	expect_log(t, "overlay_place canvas bottom 0", "show canvas", "canvas_redraw", "place canvas 176 18.25 48 48")
	pull(&p, .Move, 30) // past the end: pos 1
	testing.expect_value(t, h.pull.pos, 1)
	testing.expect_value(t, p.refreshed, 0)
	pull(&p, .Up, 30)
	testing.expect_value(t, p.refreshed, 1)
	testing.expect(t, settle() > 5)
	testing.expect(t, canvas_hidden(&p))
	testing.expect_value(t, h.pull.state, Refresh_Indicator{}.state)

	// Shown again by the next pull.
	pull(&p, .Move, 10)
	testing.expect(t, !canvas_hidden(&p))
	pull(&p, .Cancel, 10)
	settle()
	testing.expect(t, canvas_hidden(&p))
	testing.expect_value(t, p.refreshed, 1)
}

// Let go short of the end, or cancelled after it, the indicator slides back without a refresh.
@(test)
test_scroll_refresh_short_and_cancel :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_clock = fake_clock
	defer g_clock = nil
	p: Refresh_Page
	run(refresh_page(&p))
	mock_page_size(400, 100)
	pull(&p, .Move, 18) // armed (pos 0.9 ≥ 2/3), not at the end
	pull(&p, .Up, 18)
	settle()
	testing.expect_value(t, p.refreshed, 0)
	testing.expect(t, canvas_hidden(&p))

	pull(&p, .Move, 40)
	pull(&p, .Cancel, 40)
	settle()
	testing.expect_value(t, p.refreshed, 0)
	testing.expect(t, canvas_hidden(&p))

	// A Move while it settles is no pull.
	pull(&p, .Move, 40)
	pull(&p, .Up, 40)
	testing.expect_value(t, p.refreshed, 1)
	pull(&p, .Move, 40)
	pull(&p, .Up, 40)
	testing.expect_value(t, p.refreshed, 1)
	settle()
}

// A page popped while its indicator settles: the frame timer is cancelled, and the pull of a
// detached page does nothing.
@(test)
test_scroll_refresh_popped :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_clock = fake_clock
	defer g_clock = nil
	run({title = "Root", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "root"})) }})
	p: Refresh_Page
	push(refresh_page(&p))
	mock_page_size(400, 100)
	h, _ := handle_get(p.scroll, "test", #location())
	pull(&p, .Move, 40)
	scroll_pull_notify(h, .Up, 40)
	testing.expect_value(t, p.refreshed, 1)
	testing.expect_value(t, len(mock.timers), 1)
	callback_enter()
	pop()
	callback_exit()
	mock_log_clear()
	mock_fire_timers() // cancelled: nothing
	expect_log(t)
}

// Without on_refresh the Scroll is its own view and a pull does nothing.
@(test)
test_scroll_refresh_none :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	s: Scroll_Handle
	run({title = "S", user = &s, build = proc(user: rawptr, _: Page_Handle) -> View {
		(^Scroll_Handle)(user)^ = scroll_create({child = view(label_create({text = "x"}))})
		return view((^Scroll_Handle)(user)^)
	}})
	mock_page_size(400, 100)
	h, _ := handle_get(s, "test", #location())
	testing.expect(t, view(s) == h.root && h.outer == nil)
	mock_log_clear()
	scroll_pull_notify(h, .Move, 50)
	scroll_pull_notify(h, .Up, 50)
	expect_log(t)
}

// The tester: a drag down from the top refreshes; one that starts scrolled down only scrolls, and a
// tap inside still taps.
@(test)
test_tester_scroll_refresh :: proc(t: ^testing.T) {
	Tap_Page :: struct {
		scroll:    Scroll_Handle,
		refreshed: int,
		tapped:    int,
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
		p.scroll = scroll_create({child = view(column_create(rows[:])), user = p,
			on_refresh = proc(user: rawptr) { (^Tap_Page)(user).refreshed += 1 }})
		return view(p.scroll)
	}})
	list := find_type("SingleChildScrollView")
	testing.expect(t, tester_drag(w, list, 0, 300))
	testing.expect_value(t, p.refreshed, 1)
	testing.expect_value(t, p.tapped, 0)
	tester_pump(w, 1000)

	testing.expect(t, tester_drag(w, list, 0, 40)) // short of a quarter
	tester_pump(w, 1000)
	testing.expect_value(t, p.refreshed, 1)

	scroll_to(p.scroll, 100)
	tester_pump(w, 0)
	testing.expect(t, tester_drag(w, list, 0, 300)) // scrolls back to the top, no pull
	tester_pump(w, 1000)
	testing.expect_value(t, p.refreshed, 1)
	testing.expect_value(t, scroll_offset(p.scroll), 0)

	// Up first, then down past where it began: a scroll, no pull.
	g := tester_press(w, list)
	tester_move(w, g, 0, -100)
	tester_move(w, g, 0, 300)
	tester_up(w, g)
	tester_pump(w, 1000)
	testing.expect_value(t, p.refreshed, 1)

	testing.expect(t, tester_tap(w, find_text("row 2")))
	testing.expect_value(t, p.tapped, 1)

	// find_widget finds the Scroll by its handle.
	testing.expect(t, tester_drag(w, find_widget(p.scroll), 0, 300))
	tester_pump(w, 1000)
	testing.expect_value(t, p.refreshed, 2)
}

// A press the barrier swallowed still pulls, and its release ends the pull.
@(test)
test_tester_scroll_refresh_barrier :: proc(t: ^testing.T) {
	Barrier_Page :: struct {
		scroll:    Scroll_Handle,
		refreshed: int,
	}
	p: Barrier_Page
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "B", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Barrier_Page)(user)
		p.scroll = scroll_create({child = view(label_create({text = "x"})), user = p,
			on_refresh = proc(user: rawptr) { (^Barrier_Page)(user).refreshed += 1 },
			barrier = proc(user: rawptr, x, y: f64) -> bool { return true }})
		return view(p.scroll)
	}})
	testing.expect(t, tester_drag(w, find_widget(p.scroll), 0, 300))
	tester_pump(w, 1000)
	testing.expect_value(t, p.refreshed, 1)
}

// With Tester_Options.mouse a drag down from the top is no pull, as on the desktops.
@(test)
test_tester_scroll_refresh_mouse :: proc(t: ^testing.T) {
	p: Refresh_Page
	w := tester_begin(t, {mouse = true})
	defer tester_end(w)
	tester_run(w, refresh_page(&p))
	testing.expect(t, tester_drag(w, find_widget(p.scroll), 0, 300))
	tester_pump(w, 1000)
	testing.expect_value(t, p.refreshed, 0)
}
