#+build-project-name nv
#+build !js
package nv

import "core:testing"
import "core:time"

// Rows 50 high over `content`; hit kind 1 with the row as item.
List_Fixture :: struct {
	list:      Canvas_List_Handle,
	content:   f64,
	taps:      int,
	tapped:    List_Hit,
	longs:     int,
	long_ok:   bool,
	drag_ends: int,
	scrolls:   int,
	refreshes: int,
	barrier:   bool,
	wheel_own: bool,
	wheeled:   int,
}

list_fixture :: proc(f: ^List_Fixture) -> Canvas_List {
	return {
		user     = f,
		layout   = proc(user: rawptr, p: ^Painter, width: f64) -> f64 { return (^List_Fixture)(user).content },
		draw     = proc(user: rawptr, p: ^Painter, width, height, scroll: f64, press: List_Hit) {},
		hit      = proc(user: rawptr, x, y: f64) -> List_Hit {
			f := (^List_Fixture)(user)
			if y < 0 || y >= f.content do return {}
			return {kind = 1, item = int(y / 50)}
		},
		tap      = proc(user: rawptr, hit: List_Hit, x, y: f64) {
			f := (^List_Fixture)(user)
			f.taps += 1
			f.tapped = hit
		},
		long     = proc(user: rawptr, hit: List_Hit) -> bool {
			f := (^List_Fixture)(user)
			f.longs += 1
			return f.long_ok
		},
		drag_end = proc(user: rawptr, cancelled: bool) { (^List_Fixture)(user).drag_ends += 1 },
		barrier  = proc(user: rawptr, x, y: f64) -> bool { return (^List_Fixture)(user).barrier },
		scrolled = proc(user: rawptr) { (^List_Fixture)(user).scrolls += 1 },
		wheel    = proc(user: rawptr, x, y, dy: f64) -> bool {
			f := (^List_Fixture)(user)
			f.wheeled += 1
			return f.wheel_own
		},
		can_refresh = proc(user: rawptr, y: f64) -> (top: f64, ok: bool) { return 0, true },
		refresh  = proc(user: rawptr) { (^List_Fixture)(user).refreshes += 1 },
	}
}

list_fixture_page :: proc(f: ^List_Fixture) -> Page {
	return {title = "L", user = f, build = proc(user: rawptr, _: Page_Handle) -> View {
		f := (^List_Fixture)(user)
		f.list = canvas_list_create(list_fixture(f))
		return view(f.list)
	}}
}

list_fixture_canvas :: proc(f: ^List_Fixture) -> ^Canvas_State {
	return state(f.list).canvas
}

// A 200 × 400 list over 1000 of content, drawn once.
list_fixture_run :: proc(f: ^List_Fixture) {
	f.content = 1000
	run(list_fixture_page(f))
	canvas_draw_notify(list_fixture_canvas(f), nil, 200, 400)
}

// A press taps on a release over the same row; a move past the slop scrolls instead.
@(test)
test_canvas_list_tap_and_drag :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	list_fixture_run(&f)
	c := list_fixture_canvas(&f)
	w, h := canvas_list_size(f.list)
	testing.expect(t, w == 200 && h == 400)

	canvas_pointer_notify(c, .Down, 10, 120)
	canvas_pointer_notify(c, .Move, 12, 124) // within the slop
	canvas_pointer_notify(c, .Up, 12, 124)
	testing.expect_value(t, f.taps, 1)
	testing.expect_value(t, f.tapped, List_Hit{kind = 1, item = 2})

	canvas_pointer_notify(c, .Down, 10, 300)
	canvas_pointer_notify(c, .Move, 10, 200)
	canvas_pointer_notify(c, .Up, 10, 200)
	testing.expect_value(t, f.taps, 1)
	testing.expect_value(t, canvas_list_scroll(f.list), 100)
	testing.expect_value(t, f.scrolls, 1)
	x, y, at := canvas_list_press(f.list)
	testing.expect(t, x == 10 && y == 300 && at == state(f.list).press_at)

	// Past the end: clamped to content - height.
	canvas_list_scroll_to(f.list, 5000)
	testing.expect_value(t, canvas_list_scroll(f.list), 600)
	canvas_list_send(f.list, .Down, 10, 0)
	canvas_list_send(f.list, .Up, 10, 0)
	testing.expect_value(t, f.tapped, List_Hit{kind = 1, item = 12}) // content y 600
}

// A long press fires once after the timeout, and its release taps nothing; one the owner declines
// still taps.
@(test)
test_canvas_list_long_press :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	f.long_ok = true
	list_fixture_run(&f)
	c := list_fixture_canvas(&f)
	s := state(f.list)

	canvas_pointer_notify(c, .Down, 10, 10)
	mock_fire_timers() // too early
	testing.expect_value(t, f.longs, 0)
	canvas_pointer_notify(c, .Down, 10, 10)
	s.down_at = time.tick_add(s.down_at, -600 * time.Millisecond)
	mock_fire_timers()
	mock_fire_timers()
	testing.expect_value(t, f.longs, 1)
	canvas_pointer_notify(c, .Up, 10, 10)
	testing.expect_value(t, f.taps, 0)
	testing.expect_value(t, f.drag_ends, 1)

	f.long_ok = false
	canvas_pointer_notify(c, .Down, 10, 10)
	s.down_at = time.tick_add(s.down_at, -600 * time.Millisecond)
	mock_fire_timers()
	canvas_pointer_notify(c, .Up, 10, 10)
	testing.expect_value(t, f.longs, 2)
	testing.expect_value(t, f.taps, 1)
}

// A press the barrier takes does nothing else, up to its release.
@(test)
test_canvas_list_barrier :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	list_fixture_run(&f)
	c := list_fixture_canvas(&f)
	f.barrier = true
	canvas_pointer_notify(c, .Down, 10, 300)
	f.barrier = false
	canvas_pointer_notify(c, .Move, 10, 100)
	canvas_pointer_notify(c, .Up, 10, 100)
	testing.expect_value(t, f.taps, 0)
	testing.expect_value(t, canvas_list_scroll(f.list), 0)
	canvas_pointer_notify(c, .Down, 10, 10)
	canvas_pointer_notify(c, .Up, 10, 10)
	testing.expect_value(t, f.taps, 1)
}

// The wheel asks the owner first; set_scroll waits for the next layout to clamp.
@(test)
test_canvas_list_wheel_and_set_scroll :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	list_fixture_run(&f)
	c := list_fixture_canvas(&f)
	canvas_scroll_notify(c, 0, 30, {x = 5, y = 5, has_position = true})
	testing.expect_value(t, f.wheeled, 1)
	testing.expect_value(t, canvas_list_scroll(f.list), 30)
	f.wheel_own = true
	canvas_scroll_notify(c, 0, 30, {x = 5, y = 5, has_position = true})
	testing.expect_value(t, canvas_list_scroll(f.list), 30)

	f.content = 2000
	canvas_list_set_scroll(f.list, 1200) // past the old content's end
	testing.expect_value(t, f.scrolls, 1)
	canvas_draw_notify(c, nil, 200, 400)
	testing.expect_value(t, canvas_list_scroll(f.list), 1200)
	f.content = 500
	canvas_draw_notify(c, nil, 200, 400)
	testing.expect_value(t, canvas_list_scroll(f.list), 100)
}

// A pull from the top refreshes once it reached the end; an earlier release doesn't, nor does a
// drag that began below the top.
@(test)
test_canvas_list_pull_to_refresh :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	list_fixture_run(&f)
	c := list_fixture_canvas(&f)
	// The end is a quarter of the height: 100.
	canvas_pointer_notify(c, .Down, 10, 10)
	canvas_pointer_notify(c, .Move, 10, 60)
	canvas_pointer_notify(c, .Up, 10, 60)
	testing.expect_value(t, f.refreshes, 0)
	testing.expect_value(t, f.taps, 0)
	state(f.list).pull = {} // the slide back up, done

	canvas_pointer_notify(c, .Down, 10, 10)
	canvas_pointer_notify(c, .Move, 10, 80)
	canvas_pointer_notify(c, .Move, 10, 130)
	canvas_pointer_notify(c, .Up, 10, 130)
	testing.expect_value(t, f.refreshes, 1)
	testing.expect_value(t, canvas_list_scroll(f.list), 0)
	state(f.list).pull = {}

	canvas_list_scroll_to(f.list, 50)
	canvas_pointer_notify(c, .Down, 10, 10)
	canvas_pointer_notify(c, .Move, 10, 300)
	canvas_pointer_notify(c, .Up, 10, 300)
	testing.expect_value(t, f.refreshes, 1)
}

// A cancelled pull slides back without refreshing; a stray Up after a long press ends nothing twice.
@(test)
test_canvas_list_cancel :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	f.long_ok = true
	list_fixture_run(&f)
	c := list_fixture_canvas(&f)
	canvas_pointer_notify(c, .Down, 10, 10)
	canvas_pointer_notify(c, .Move, 10, 130)
	canvas_pointer_notify(c, .Cancel, 10, 130)
	testing.expect_value(t, f.refreshes, 0)
	testing.expect(t, state(f.list).pull.state == .Cancel)
	state(f.list).pull = {}

	s := state(f.list)
	canvas_pointer_notify(c, .Down, 10, 10)
	s.down_at = time.tick_add(s.down_at, -600 * time.Millisecond)
	mock_fire_timers()
	mock_fire_timers()
	canvas_pointer_notify(c, .Up, 10, 10)
	canvas_list_send(f.list, .Up, 10, 10)
	testing.expect_value(t, f.longs, 1)
	testing.expect_value(t, f.drag_ends, 1)
}

// The long-press timer skips a held list that has no `long`.
@(test)
test_canvas_list_long_press_other :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: List_Fixture
	f.long_ok = true
	list_fixture_run(&f)
	callback_enter()
	l := list_fixture(&f)
	l.long = nil
	b := canvas_list_create(l)
	callback_exit()
	canvas_pointer_notify(state(b).canvas, .Down, 10, 10)
	state(b).down_at = time.tick_add(state(b).down_at, -600 * time.Millisecond)
	canvas_pointer_notify(list_fixture_canvas(&f), .Down, 10, 10)
	s := state(f.list)
	s.down_at = time.tick_add(s.down_at, -600 * time.Millisecond)
	mock_fire_timers()
	testing.expect_value(t, f.longs, 1)
}

// A light / dark flip repaints every live list (the default colours are the palette's).
@(test)
test_canvas_list_follows_theme :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	theme_set({mode = .System})
	f: List_Fixture
	list_fixture_run(&f)
	clear(&mock.log)
	mock.system_dark = true
	theme_notify()
	expect_log(t, "theme_recolor true", "canvas_redraw")
}

// A popped page's list hears nothing from a long-press timer still pending.
@(test)
test_canvas_list_popped :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.retire = .Later
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	f: List_Fixture
	f.content, f.long_ok = 1000, true
	callback_enter()
	push(list_fixture_page(&f))
	callback_exit()
	c := list_fixture_canvas(&f)
	canvas_draw_notify(c, nil, 200, 400)
	canvas_pointer_notify(c, .Down, 10, 10)
	s := state(f.list)
	s.down_at = time.tick_add(s.down_at, -600 * time.Millisecond)
	callback_enter()
	pop()
	callback_exit()
	testing.expect(t, g_canvas_lists != nil) // parked, not retired yet
	mock_fire_timers()
	testing.expect_value(t, f.longs, 0)
	mock_retire_parked()
	testing.expect(t, g_canvas_lists == nil)
}

// The indicator arms at 2/3 and stays armed; only a release at the end refreshes.
@(test)
test_refresh_indicator :: proc(t: ^testing.T) {
	r: Refresh_Indicator
	testing.expect(t, !refresh_indicator_drag(&r, -10, 400, false)) // may not refresh
	testing.expect(t, !refresh_indicator_drag(&r, 10, 400, true))   // not past the top
	testing.expect(t, refresh_indicator_drag(&r, -70, 400, true))
	testing.expect(t, r.armed && r.pos == 0.7)
	testing.expect(t, refresh_indicator_drag(&r, -10, 400, true))
	testing.expect_value(t, r.pos, 1 / PULL_LIMIT) // armed: held at 2/3
	pulled, refresh := refresh_indicator_release(&r)
	testing.expect(t, pulled && !refresh && r.state == .Cancel)
	pulled, refresh = refresh_indicator_release(&r)
	testing.expect(t, !pulled && !refresh)

	r = {}
	refresh_indicator_drag(&r, -200, 400, true)
	testing.expect_value(t, r.pos, 1.0)
	pulled, refresh = refresh_indicator_release(&r)
	testing.expect(t, pulled && refresh && r.state == .Snap)
}

@(private = "file") g_fling_now: time.Tick
@(private = "file") fling_clock :: proc() -> time.Tick { return g_fling_now }
@(private = "file") fling_advance :: proc(ms: int) { g_fling_now._nsec += i64(ms) * 1e6 }

// A 200 × 400 list over 3000 of content under `physics`, on the fake clock; the finger goes from
// y 300 to `to` in 10 ms steps of `step` and lets go.
@(private = "file")
fling_run :: proc(f: ^List_Fixture, physics: List_Physics) -> ^Canvas_State {
	g_list_physics = physics
	g_clock = fling_clock
	g_fling_now = {}
	f.content = 3000
	run(list_fixture_page(f))
	c := list_fixture_canvas(f)
	canvas_draw_notify(c, nil, 200, 400)
	return c
}

@(private = "file")
fling_swipe :: proc(c: ^Canvas_State, from, step: f64, steps: int) {
	canvas_pointer_notify(c, .Down, 10, from)
	y := from
	for _ in 0 ..< steps {
		fling_advance(10)
		y += step
		canvas_pointer_notify(c, .Move, 10, y)
	}
	canvas_pointer_notify(c, .Up, 10, y)
}

// Draws frames 16 ms apart until the fling stops (at most `ms`).
@(private = "file")
fling_settle :: proc(f: ^List_Fixture, c: ^Canvas_State, ms: int) {
	for _ in 0 ..< ms / 16 {
		fling_advance(16)
		canvas_draw_notify(c, nil, 200, 400)
		if state(f.list).fling.mode == .None do break
	}
}

// Android: a swipe up at 2000 points/s coasts on ClampingScrollSimulation's curve (647 points
// further for that speed), and `scrolled` hears of it after the frames.
@(test)
test_canvas_list_fling_clamping :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_list_physics = .None
	defer g_clock = nil
	f: List_Fixture
	c := fling_run(&f, .Clamping)
	fling_swipe(c, 300, -20, 6) // 120 points
	testing.expect_value(t, canvas_list_scroll(f.list), 120)
	scrolls := f.scrolls
	fling_settle(&f, c, 3000)
	testing.expect(t, abs(canvas_list_scroll(f.list) - (120 + 647)) <= 3, "coasts as Android does")
	mock_fire_timers()
	testing.expect(t, f.scrolls > scrolls, "scrolled after the frames")

	// Into the top: stops there.
	fling_swipe(c, 100, 20, 6)
	fling_settle(&f, c, 3000)
	testing.expect_value(t, canvas_list_scroll(f.list), 0)
}

// A finger that stops before letting go doesn't fling.
@(test)
test_canvas_list_fling_pause :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_list_physics = .None
	defer g_clock = nil
	f: List_Fixture
	c := fling_run(&f, .Clamping)
	canvas_pointer_notify(c, .Down, 10, 300)
	fling_advance(10)
	canvas_pointer_notify(c, .Move, 10, 200)
	fling_advance(60)
	canvas_pointer_notify(c, .Up, 10, 200)
	testing.expect_value(t, state(f.list).fling.mode, List_Fling{}.mode)
	testing.expect_value(t, canvas_list_scroll(f.list), 100)
}

// iOS: a fast fling past the end overshoots it and springs back to rest there; a drag past the
// end moves less than the finger and springs back when let go.
@(test)
test_canvas_list_fling_bouncing :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_list_physics = .None
	defer g_clock = nil
	f: List_Fixture
	c := fling_run(&f, .Bouncing)
	canvas_list_scroll_to(f.list, 2400) // the end is 2600
	fling_swipe(c, 300, -40, 5) // 4000 points/s
	beyond := 0.0
	for _ in 0 ..< 200 {
		fling_advance(16)
		canvas_draw_notify(c, nil, 200, 400)
		beyond = max(beyond, canvas_list_scroll(f.list) - 2600)
		if state(f.list).fling.mode == .None do break
	}
	testing.expect(t, beyond > 0, "overshoots the end")
	testing.expect_value(t, canvas_list_scroll(f.list), 2600)

	canvas_pointer_notify(c, .Down, 10, 300)
	for i in 1 ..= 10 do canvas_pointer_notify(c, .Move, 10, 300 - 10 * f64(i)) // 100 past the end
	past := canvas_list_scroll(f.list) - 2600
	testing.expect(t, past > 10 && past < 70, "resists past the end")
	fling_advance(100)
	canvas_pointer_notify(c, .Up, 10, 190)
	fling_settle(&f, c, 3000)
	testing.expect_value(t, canvas_list_scroll(f.list), 2600)
}

// iOS: a press during the spring back holds the list past the end; its release springs it back.
@(test)
test_canvas_list_bounce_held :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_list_physics = .None
	defer g_clock = nil
	f: List_Fixture
	c := fling_run(&f, .Bouncing)
	canvas_list_scroll_to(f.list, 2600)
	canvas_pointer_notify(c, .Down, 10, 300)
	for i in 1 ..= 10 do canvas_pointer_notify(c, .Move, 10, 300 - 10 * f64(i))
	fling_advance(100)
	canvas_pointer_notify(c, .Up, 10, 200)
	fling_advance(16)
	canvas_draw_notify(c, nil, 200, 400)
	held := canvas_list_scroll(f.list)
	testing.expect(t, held > 2600, "still past the end")

	canvas_pointer_notify(c, .Down, 10, 100)
	canvas_draw_notify(c, nil, 200, 400)
	testing.expect_value(t, canvas_list_scroll(f.list), held)
	canvas_pointer_notify(c, .Up, 10, 100)
	fling_settle(&f, c, 3000)
	testing.expect_value(t, canvas_list_scroll(f.list), 2600)
	testing.expect_value(t, f.taps, 0)
}

// A press while it flings stops it and taps nothing.
@(test)
test_canvas_list_fling_caught :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_list_physics = .None
	defer g_clock = nil
	f: List_Fixture
	c := fling_run(&f, .Bouncing)
	fling_swipe(c, 300, -20, 6)
	fling_settle(&f, c, 100)
	at := canvas_list_scroll(f.list)
	canvas_pointer_notify(c, .Down, 10, 100)
	canvas_pointer_notify(c, .Up, 10, 100)
	fling_advance(100)
	canvas_draw_notify(c, nil, 200, 400)
	testing.expect_value(t, canvas_list_scroll(f.list), at)
	testing.expect_value(t, f.taps, 0)
}

// iOS: a pull from the top refreshes, at rest or while a fling's bounce off the top settles.
@(test)
test_canvas_list_pull_bouncing :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_list_physics = .None
	defer g_clock = nil
	f: List_Fixture
	c := fling_run(&f, .Bouncing)
	pull :: proc(c: ^Canvas_State) {
		canvas_pointer_notify(c, .Down, 10, 10)
		for y := 20.0; y <= 160; y += 10 {
			fling_advance(16)
			canvas_pointer_notify(c, .Move, 10, y)
		}
		fling_advance(16)
		canvas_pointer_notify(c, .Up, 10, 160)
	}
	pull(c)
	testing.expect_value(t, f.refreshes, 1)
	fling_settle(&f, c, 2000)
	state(f.list).pull = {}

	canvas_list_scroll_to(f.list, 100)
	fling_swipe(c, 100, 40, 5) // down, into the top
	fling_settle(&f, c, 300)
	pull(c)
	testing.expect_value(t, f.refreshes, 2)
}
