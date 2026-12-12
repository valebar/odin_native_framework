#+build-project-name nv
#+build !js
package nv

import "core:testing"

Mock_Tips :: struct {
	canvas:  ^Canvas_State,
	kinds:   [dynamic]Pointer,
	tips:    bool, // draw the tooltip areas
	barrier: bool,
}

mock_tips_page :: proc(user: rawptr, _: Page_Handle) -> View {
	mt := (^Mock_Tips)(user)
	mt.canvas = state(canvas_create({
		on_draw = proc(user: rawptr, p: ^Painter, width, height: f64) {
			mt := (^Mock_Tips)(user)
			auto_region(p, .Region, 0, 0, 100, 100, type = "Card") // no tooltip: not kept
			if !mt.tips do return
			auto_region(p, .Control, 10, 10, 40, 40, tooltip = "Under")
			auto_region(p, .Control, 30, 30, 40, 40, tooltip = "Over")
			clip_push(p, 0, 0, 60, 100)
			auto_region(p, .Control, 50, 80, 40, 10, tooltip = "Clipped") // cut to 50..60
			clip_pop(p)
			if mt.barrier do auto_region(p, .Barrier, 0, 0, 45, 45)
		},
		on_pointer = proc(user: rawptr, kind: Pointer, x, y: f64) {
			append(&(^Mock_Tips)(user).kinds, kind)
		},
		user = mt,
	}))
	return mt.canvas.root
}

// Without automation a draw keeps its tooltip areas, the topmost one answers, a barrier hides the
// ones under it, and a draw without any allocates nothing.
@(test)
test_tooltip_regions :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mt: Mock_Tips
	defer delete(mt.kinds)
	run({title = "T", build = mock_tips_page, user = &mt})
	h := mt.canvas
	canvas_draw_notify(h, nil, 200, 200)
	testing.expect(t, h.tips == nil, "no tooltip, nothing kept")

	mt.tips = true
	canvas_draw_notify(h, nil, 200, 200)
	text, rect, ok := tip_at(h, 35, 35)
	testing.expect(t, ok && text == "Over", "the topmost area")
	testing.expect_value(t, rect, [4]f64{30, 30, 40, 40})
	text, _, _ = tip_at(h, 15, 15)
	testing.expect_value(t, text, "Under")
	text, rect, _ = tip_at(h, 55, 85)
	testing.expect_value(t, text, "Clipped")
	testing.expect_value(t, rect, [4]f64{50, 80, 10, 10})
	_, _, ok = tip_at(h, 65, 85)
	testing.expect(t, !ok, "outside the clip")
	_, _, ok = tip_at(h, 150, 150)
	testing.expect(t, !ok, "nothing there")

	mt.barrier = true
	canvas_draw_notify(h, nil, 200, 200)
	_, _, ok = tip_at(h, 35, 35)
	testing.expect(t, !ok, "under the barrier")
	text, _, _ = tip_at(h, 60, 60)
	testing.expect_value(t, text, "Over")

	mt.tips = false
	canvas_draw_notify(h, nil, 200, 200)
	testing.expect_value(t, len(h.tips.items), 0)
	testing.expect(t, !g_auto.on, "automation stayed off")
}

// A finger held still on a tooltip area: the press ends with Cancel, the bubble shows, the press's
// Moves and Up are dropped, and the bubble goes TIP_HIDE_MS after the finger lifts.
@(test)
test_tooltip_long_press :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mt := Mock_Tips{tips = true}
	defer delete(mt.kinds)
	run({title = "T", build = mock_tips_page, user = &mt})
	h := mt.canvas
	canvas_draw_notify(h, nil, 200, 200)
	mock_log_clear()

	canvas_pointer_notify(h, .Down, 35, 35, touch = true)
	canvas_pointer_notify(h, .Move, 38, 38, touch = true) // within the slop
	mock_fire_timers()
	expect_log(t, "post_delayed 500", "tip_bubble_show Over [30, 30, 40, 40]")
	canvas_pointer_notify(h, .Move, 80, 80, touch = true)
	canvas_pointer_notify(h, .Up, 80, 80, touch = true)
	testing.expect_value(t, len(mt.kinds), 3)
	testing.expect(t, mt.kinds[0] == .Down && mt.kinds[1] == .Move && mt.kinds[2] == .Cancel, "Down, Move, Cancel")
	mock_fire_timers()
	expect_log(t, "post_delayed 1500", "tip_bubble_hide")

	// A new press is delivered again; moving past the slop, lifting early or a mouse shows nothing.
	clear(&mt.kinds)
	canvas_pointer_notify(h, .Down, 35, 35, touch = true)
	canvas_pointer_notify(h, .Move, 50, 50, touch = true)
	mock_fire_timers()
	canvas_pointer_notify(h, .Up, 50, 50, touch = true)
	canvas_pointer_notify(h, .Down, 35, 35, touch = true)
	canvas_pointer_notify(h, .Up, 35, 35, touch = true)
	mock_fire_timers()
	canvas_pointer_notify(h, .Down, 35, 35, touch = false)
	mock_fire_timers()
	canvas_pointer_notify(h, .Up, 35, 35, touch = false)
	canvas_pointer_notify(h, .Down, 150, 150, touch = true) // no tooltip there
	mock_fire_timers()
	canvas_pointer_notify(h, .Cancel, 150, 150, touch = true) // the platform's
	expect_log(t, "post_delayed 500", "post_delayed 500")
	testing.expect_value(t, len(mt.kinds), 9)
	testing.expect(t, mt.kinds[8] == .Cancel, "the platform's Cancel is delivered")

	// Another press takes a shown bubble away at once.
	canvas_pointer_notify(h, .Down, 35, 35, touch = true)
	mock_fire_timers()
	canvas_pointer_notify(h, .Up, 35, 35, touch = true)
	canvas_pointer_notify(h, .Down, 150, 150, touch = true)
	canvas_pointer_notify(h, .Up, 150, 150, touch = true)
	mock_fire_timers() // the old hide timer finds nothing to do
	expect_log(t, "post_delayed 500", "tip_bubble_show Over [30, 30, 40, 40]", "post_delayed 1500", "tip_bubble_hide")
}

// A native view's own tooltip held by touch (iOS): its end lets the bubble go TIP_HIDE_MS later; a
// canvas's press or another view's takes it away at once, and a stale timer does nothing.
@(test)
test_tooltip_view_press :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mt := Mock_Tips{tips = true}
	defer delete(mt.kinds)
	run({title = "T", build = mock_tips_page, user = &mt})
	h := mt.canvas
	canvas_draw_notify(h, nil, 200, 200)
	mock_log_clear()
	a, b := View(uintptr(1)), View(uintptr(2)) // tip_view_press only compares them

	tip_view_press(a, true)
	tip_view_press(b, false) // not its press
	tip_view_press(a, false)
	mock_fire_timers()
	expect_log(t, "post_delayed 1500", "tip_bubble_hide")

	tip_view_press(a, true)
	tip_view_press(a, false)
	tip_view_press(b, true) // hides a's at once
	mock_fire_timers()      // a's timer is stale
	canvas_pointer_notify(h, .Down, 150, 150, touch = true) // hides b's
	canvas_pointer_notify(h, .Up, 150, 150, touch = true)
	expect_log(t, "post_delayed 1500", "tip_bubble_hide", "tip_bubble_hide")
	testing.expect(t, g_tip.bubble_view == nil, "none left")
}

// Hover arms the native tooltip per area; a press or a scroll takes it away until the pointer
// leaves the area; a redraw that moves the area away takes it away too.
@(test)
test_tooltip_hover :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mt := Mock_Tips{tips = true}
	defer delete(mt.kinds)
	run({title = "T", build = mock_tips_page, user = &mt})
	h := mt.canvas
	canvas_draw_notify(h, nil, 200, 200)
	mock_log_clear()

	canvas_hover_notify(h, 15, 15)
	canvas_hover_notify(h, 16, 16) // the same area
	canvas_hover_notify(h, 35, 35)
	canvas_hover_notify(h, 150, 150)
	canvas_hover_notify(h, 35, 35)
	expect_log(t, "canvas_tooltip Under [10, 10, 40, 40]", "canvas_tooltip Over [30, 30, 40, 40]", "canvas_tooltip off", "canvas_tooltip Over [30, 30, 40, 40]")
	testing.expect_value(t, tip_hover_text(h), "Over")

	canvas_pointer_notify(h, .Down, 35, 35, touch = false)
	canvas_pointer_notify(h, .Up, 35, 35, touch = false)
	canvas_hover_notify(h, 36, 36) // still blocked
	canvas_hover_notify(h, 15, 15) // another area
	expect_log(t, "canvas_tooltip off", "canvas_tooltip Under [10, 10, 40, 40]")

	canvas_scroll_notify(h, 0, 10)
	canvas_hover_notify(h, 16, 16)
	expect_log(t, "canvas_tooltip off")

	canvas_hover_notify(h, 150, 150)
	canvas_hover_notify(h, 35, 35)
	mt.tips = false
	canvas_draw_notify(h, nil, 200, 200)
	expect_log(t, "canvas_tooltip Over [30, 30, 40, 40]", "canvas_tooltip off")

	mt.tips = true
	canvas_draw_notify(h, nil, 200, 200) // shows it again at the resting pointer
	canvas_hover_notify(h, 0, 0, inside = false)
	testing.expect(t, g_tip.hover == nil, "left")
	expect_log(t, "clip_push 0 0 60 100", "clip_pop", "canvas_tooltip Over [30, 30, 40, 40]", "canvas_tooltip off")

	// A pushed page takes it away.
	canvas_hover_notify(h, 35, 35)
	push({title = "P", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "p"})) }})
	expect_log(t, "canvas_tooltip Over [30, 30, 40, 40]", "canvas_tooltip off", "label_init p", "nav_push P")
}

// view_set_auto's tooltip is the view's native one, automation or not.
@(test)
test_view_tooltip :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "V", build = proc(_: rawptr, _: Page_Handle) -> View {
		l := label_create({text = "x"})
		view_set_auto(l, "Thing", tooltip = "Help")
		view_set_auto(l, "Thing")
		return view(l)
	}})
	expect_log(t, "theme_apply_mode System", "label_init x", "view_set_tooltip label Help", "nav_push V")
}

// Flutter's positionDependentBox: below the centre by 24, above when only that fits, clamped.
@(test)
test_tooltip_bubble_box :: proc(t: ^testing.T) {
	testing.expect_value(t, tip_bubble_size({50, 17}), [2]f64{82, 32})
	testing.expect_value(t, tip_bubble_box({100, 100}, {82, 32}, {400, 800}), [4]f64{59, 124, 82, 32})
	testing.expect_value(t, tip_bubble_box({100, 780}, {82, 32}, {400, 800}), [4]f64{59, 724, 82, 32})
	testing.expect_value(t, tip_bubble_box({5, 100}, {82, 32}, {400, 800}), [4]f64{10, 124, 82, 32})
	testing.expect_value(t, tip_bubble_box({395, 100}, {82, 32}, {400, 800}), [4]f64{308, 124, 82, 32})
	testing.expect_value(t, tip_bubble_box({50, 100}, {390, 32}, {400, 800}), [4]f64{5, 124, 390, 32})
}
