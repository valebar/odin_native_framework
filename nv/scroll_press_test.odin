#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:testing"

// A Scroll whose barrier and hdrag log what the app hears.
@(private = "file")
Press_Page :: struct {
	scroll:  Scroll_Handle,
	log:     [dynamic]string,
	barrier: bool, // the barrier's answer; false at the build: no barrier
	take:    bool, // hdrag's answer to a start
	pop:     bool, // and the start pops the page
}

@(private = "file")
press_page :: proc(p: ^Press_Page) -> Page {
	return {title = "P", user = p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Press_Page)(user)
		s := Scroll{
			user = p,
			child = view(label_create({text = "c"})),
			hdrag = proc(user: rawptr, x, y, dx: f64, start: bool) -> bool {
				p := (^Press_Page)(user)
				append(&p.log, start ? fmt.aprintf("start %v %v", x, y) : fmt.aprintf("move %v %v %v", x, y, dx))
				if start && p.pop do pop()
				return p.take
			},
			hdrag_end = proc(user: rawptr, cancelled: bool) { append(&(^Press_Page)(user).log, fmt.aprintf("end %v", cancelled)) },
		}
		if p.barrier do s.barrier = proc(user: rawptr, x, y: f64) -> bool {
			p := (^Press_Page)(user)
			append(&p.log, fmt.aprintf("barrier %v %v", x, y))
			return p.barrier
		}
		p.scroll = scroll_create(s)
		return view(p.scroll)
	}}
}

@(private = "file")
press_log_clear :: proc(p: ^Press_Page) {
	for s in p.log do delete(s)
	clear(&p.log)
}

@(private = "file")
expect_press_log :: proc(t: ^testing.T, p: ^Press_Page, want: ..string, loc := #caller_location) {
	testing.expectf(t, len(p.log) == len(want), "got %v, want %v", p.log[:], want, loc = loc)
	for i in 0 ..< min(len(p.log), len(want)) do testing.expect_value(t, p.log[i], want[i], loc = loc)
	press_log_clear(p)
}

// A press the barrier swallows is its own to the end; the barrier hears it in content points, and
// not again when the backend asked it already.
@(test)
test_scroll_press_barrier :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Press_Page{barrier = true}
	defer { press_log_clear(&p); delete(p.log) }
	run(press_page(&p))
	h := state(p.scroll)
	h.offset = 30 // where the platform scrolled
	testing.expect_value(t, scroll_press(h, .Down, 5, 10), Press_Verdict.Swallow)
	testing.expect_value(t, scroll_press(h, .Move, 50, 10), Press_Verdict.Swallow)
	testing.expect_value(t, scroll_press(h, .Up, 50, 10), Press_Verdict.Swallow)
	expect_press_log(t, &p, "barrier 5 40")

	p.barrier = false // declined: hdrag watches it
	testing.expect_value(t, scroll_press(h, .Down, 5, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Up, 5, 10), Press_Verdict.Pass)
	testing.expect_value(t, scroll_press(h, .Down, 5, 10, barrier = false), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Cancel, 5, 10), Press_Verdict.Pass)
	expect_press_log(t, &p, "barrier 5 40")
}

// A press that goes sideways past the slop first is hdrag's from that move on: its start where it
// went down, each move's dx, the end at the release. Within the slop it stays the platform's.
@(test)
test_scroll_press_hdrag_takes :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Press_Page{take = true}
	defer { press_log_clear(&p); delete(p.log) }
	run(press_page(&p))
	h := state(p.scroll)
	h.offset = 30
	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 95, 12), Press_Verdict.Watch) // within the slop
	testing.expect_value(t, scroll_press(h, .Move, 85, 14), Press_Verdict.Take)
	testing.expect_value(t, scroll_press(h, .Move, 80, 50), Press_Verdict.Held) // however it goes now
	testing.expect_value(t, scroll_press(h, .Up, 80, 50), Press_Verdict.Held)
	testing.expect_value(t, scroll_press(h, .Move, 70, 50), Press_Verdict.Pass) // over
	expect_press_log(t, &p, "start 100 40", "move 85 44 -10", "move 80 80 -5", "end false")

	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 120, 10), Press_Verdict.Take)
	testing.expect_value(t, scroll_press(h, .Cancel, 120, 10), Press_Verdict.Held)
	expect_press_log(t, &p, "start 100 40", "move 120 40 20", "end true")
}

// A press that goes down first, or once the Scroll scrolled, the pull began, the platform's drag
// began or a child claimed it, stays the platform's: hdrag never hears of it. One hdrag declines
// is the platform's too.
@(test)
test_scroll_press_scroll_wins :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Press_Page{take = true}
	defer { press_log_clear(&p); delete(p.log) }
	run(press_page(&p))
	h := state(p.scroll)
	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 88, 22), Press_Verdict.Pass) // as far down as sideways
	testing.expect_value(t, scroll_press(h, .Move, 50, 22), Press_Verdict.Pass)

	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	h.offset = 5 // a fling, or the platform's own drag
	testing.expect_value(t, scroll_press(h, .Move, 80, 10), Press_Verdict.Pass)
	h.offset = 0

	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 80, 10, scrolled = true), Press_Verdict.Pass)

	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	h.drag_pull = true
	testing.expect_value(t, scroll_press(h, .Move, 80, 10), Press_Verdict.Pass)
	h.drag_pull = false
	expect_press_log(t, &p)

	p.take = false
	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 80, 10), Press_Verdict.Pass)
	testing.expect_value(t, scroll_press(h, .Move, 60, 10), Press_Verdict.Pass)
	testing.expect_value(t, scroll_press(h, .Up, 60, 10), Press_Verdict.Pass)
	expect_press_log(t, &p, "start 100 10")
}

// A Down ends a taken press whose end never came. Once the page is gone the app hears nothing
// more, but the rest of a taken press stays hdrag's; a start that pops the page still takes it.
@(test)
test_scroll_press_stale_and_gone :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "Root", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "root"})) }})
	p := Press_Page{take = true}
	defer { press_log_clear(&p); delete(p.log) }
	callback_enter()
	push(press_page(&p))
	callback_exit()
	h := state(p.scroll)
	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 80, 10), Press_Verdict.Take)
	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	expect_press_log(t, &p, "start 100 10", "move 80 10 -20", "end true")

	testing.expect_value(t, scroll_press(h, .Move, 80, 10), Press_Verdict.Take)
	callback_enter() // something else pops the page meanwhile
	pop()
	testing.expect_value(t, scroll_press(h, .Move, 70, 10), Press_Verdict.Held)
	testing.expect_value(t, scroll_press(h, .Up, 70, 10), Press_Verdict.Held)
	callback_exit()
	expect_press_log(t, &p, "start 100 10", "move 80 10 -20")

	p.pop = true
	callback_enter()
	push(press_page(&p))
	callback_exit()
	h = state(p.scroll)
	callback_enter() // h stays until the press's callback returns
	testing.expect_value(t, scroll_press(h, .Down, 100, 10), Press_Verdict.Watch)
	testing.expect_value(t, scroll_press(h, .Move, 80, 10), Press_Verdict.Take)
	testing.expect_value(t, scroll_press(h, .Move, 70, 10), Press_Verdict.Held)
	testing.expect_value(t, scroll_press(h, .Up, 70, 10), Press_Verdict.Held)
	callback_exit()
	expect_press_log(t, &p, "start 100 10")
}
