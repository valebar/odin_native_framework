#+build-project-name nv
#+build !js
package nv

import "core:testing"

Mock_Cursors :: struct {
	canvas:  ^Canvas_State,
	areas:   bool,
	barrier: bool,
	moved:   bool, // the Over area drawn elsewhere
}

mock_cursors_page :: proc(user: rawptr, _: Page_Handle) -> View {
	mc := (^Mock_Cursors)(user)
	mc.canvas = state(canvas_create({
		on_draw = proc(user: rawptr, p: ^Painter, width, height: f64) {
			mc := (^Mock_Cursors)(user)
			auto_region(p, .Region, 0, 0, 100, 100, type = "Card") // no cursor: not kept
			if !mc.areas do return
			auto_region(p, .Control, 10, 10, 40, 40, cursor = .Click)
			auto_region(p, .Control, 30, 30, 40, 40, tooltip = "Tip") // a tooltip only: no cursor of its own
			auto_region(p, .Control, mc.moved ? 130 : 60, 60, 20, 20, cursor = .Resize_Column)
			if mc.barrier do auto_region(p, .Barrier, 0, 0, 45, 45)
		},
		user = mc,
	}))
	return mc.canvas.root
}

// Without automation a draw keeps its cursor areas: the topmost with a cursor answers, a tooltip
// area doesn't hide one under it, a barrier hides the ones under it, and a draw without any
// allocates nothing.
@(test)
test_cursor_regions :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mc: Mock_Cursors
	run({title = "C", build = mock_cursors_page, user = &mc})
	h := mc.canvas
	canvas_draw_notify(h, nil, 200, 200)
	testing.expect(t, h.tips == nil, "no cursor, nothing kept")

	mc.areas = true
	canvas_draw_notify(h, nil, 200, 200)
	testing.expect_value(t, cursor_at(h, 15, 15), Cursor.Click)
	testing.expect_value(t, cursor_at(h, 35, 35), Cursor.Click) // under the tooltip area
	testing.expect_value(t, cursor_at(h, 65, 65), Cursor.Resize_Column)
	testing.expect_value(t, cursor_at(h, 55, 55), Cursor.Default) // the tooltip area alone
	testing.expect_value(t, cursor_at(h, 150, 150), Cursor.Default)
	text, _, ok := tip_at(h, 35, 35)
	testing.expect(t, ok && text == "Tip", "the tooltip still answers")
	_, _, ok = tip_at(h, 15, 15)
	testing.expect(t, !ok, "a cursor area has no tooltip")

	mc.barrier = true
	canvas_draw_notify(h, nil, 200, 200)
	testing.expect_value(t, cursor_at(h, 15, 15), Cursor.Default)
	testing.expect_value(t, cursor_at(h, 47, 47), Cursor.Click)
	testing.expect(t, !g_auto.on, "automation stayed off")
}

// Moves tell the backend each change, a redraw under a still mouse too; the override wins and
// clears; leaving gives the platform its cursor back.
@(test)
test_cursor_hover :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mc := Mock_Cursors{areas = true}
	run({title = "C", build = mock_cursors_page, user = &mc})
	h := mc.canvas
	canvas_draw_notify(h, nil, 200, 200)
	mock_log_clear()

	canvas_cursor_notify(h, 150, 150) // the default: nothing to say
	canvas_cursor_notify(h, 15, 15)
	canvas_cursor_notify(h, 20, 20) // the same
	canvas_cursor_notify(h, 65, 65)
	canvas_cursor_notify(h, 150, 150)
	expect_log(t, "canvas_cursor Click", "canvas_cursor Resize_Column", "canvas_cursor Default")
	testing.expect_value(t, canvas_cursor_now(h), Cursor.Default)

	// A redraw moves the area from under the resting mouse, then back.
	canvas_cursor_notify(h, 65, 65)
	mc.moved = true
	canvas_draw_notify(h, nil, 200, 200)
	mc.moved = false
	canvas_draw_notify(h, nil, 200, 200)
	expect_log(t, "canvas_cursor Resize_Column", "canvas_cursor Default", "canvas_cursor Resize_Column")

	// The override wins wherever the mouse is, a held button's moves outside too; .Default clears it.
	canvas_set_cursor(handle_of(h), .Grabbing)
	canvas_cursor_notify(h, 15, 15)
	canvas_cursor_notify(h, 250, -5)
	canvas_set_cursor(handle_of(h), .Grabbing)
	canvas_set_cursor(handle_of(h), .Default)
	expect_log(t, "canvas_cursor Grabbing", "canvas_cursor Default")
	testing.expect_value(t, h.cursor, Cursor.Default)

	// Leaving resets a shown cursor once; an override set meanwhile waits for the mouse.
	canvas_cursor_notify(h, 15, 15)
	canvas_cursor_notify(h, 0, 0, inside = false)
	canvas_cursor_notify(h, 0, 0, inside = false)
	testing.expect(t, g_cursor.h == nil, "left")
	canvas_set_cursor(handle_of(h), .Forbidden)
	canvas_cursor_notify(h, 150, 150)
	canvas_set_cursor(handle_of(h), .Default)
	expect_log(t, "canvas_cursor Click", "canvas_cursor Default left", "canvas_cursor Forbidden", "canvas_cursor Default")

	// A pushed page ends it.
	canvas_cursor_notify(h, 15, 15)
	push({title = "P", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "p"})) }})
	testing.expect(t, g_cursor.h == nil, "the push left it")
	expect_log(t, "canvas_cursor Click", "canvas_cursor Default left", "label_init p", "nav_push P")
}

// Leaving with nothing shown says nothing; a canvas gone while hovered is forgotten.
@(test)
test_cursor_leave_quiet :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mc := Mock_Cursors{areas = true}
	run({title = "C", build = mock_cursors_page, user = &mc})
	h := mc.canvas
	canvas_draw_notify(h, nil, 200, 200)
	mock_log_clear()
	canvas_cursor_notify(h, 150, 150)
	canvas_cursor_notify(h, 150, 150, inside = false)
	expect_log(t)
	canvas_cursor_notify(h, 15, 15)
	tip_canvas_dispose(h)
	testing.expect(t, g_cursor.h == nil && g_cursor.now == .Default, "forgotten")
	expect_log(t, "canvas_cursor Click")
}
