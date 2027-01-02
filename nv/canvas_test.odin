#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:testing"

Mock_Scroll :: struct {
	canvas: ^Canvas_State,
	calls:  int,
	dx, dy: f64,
	depth:  int,
}

mock_scroll_page :: proc(user: rawptr, page: Page_Handle) -> View {
	ms := (^Mock_Scroll)(user)
	ms.canvas = state(canvas_create({
		on_draw = proc(user: rawptr, p: ^Painter, width, height: f64) {},
		on_scroll = proc(user: rawptr, dx, dy: f64) {
			ms := (^Mock_Scroll)(user)
			ms.calls += 1
			ms.dx += dx
			ms.dy += dy
			ms.depth = g_callback_depth
		},
		user = ms,
	}))
	return ms.canvas.root
}

@(test)
test_canvas_scroll :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	ms: Mock_Scroll
	run({title = "C", build = mock_scroll_page, user = &ms})
	canvas_scroll_notify(ms.canvas, 0, SCROLL_LINE)
	canvas_scroll_notify(ms.canvas, 0, 0) // nothing to report
	canvas_scroll_notify(ms.canvas, -3, 2)
	testing.expect_value(t, ms.calls, 2)
	testing.expect_value(t, ms.dx, -3)
	testing.expect_value(t, ms.dy, SCROLL_LINE + 2)
	testing.expect_value(t, ms.depth, 1) // bracketed like every callback
	testing.expect_value(t, g_callback_depth, 0)

	ms.canvas.canvas.on_scroll = nil // optional
	canvas_scroll_notify(ms.canvas, 0, 10)
	testing.expect_value(t, ms.calls, 2)
}

Mock_Gestures :: struct {
	canvas:   ^Canvas_State,
	pointers: int,
	scales:   [dynamic]Pointer,
	scale:    f64,
	rotation: f64,
	mods:     Modifiers,
	source:   Scroll_Source,
}

// A pinch holds the pointer back until it ends; modifiers() is the event's during its callback
// only; on_scroll can ask where the scroll came from.
@(test)
test_canvas_scale_and_modifiers :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mg: Mock_Gestures
	defer delete(mg.scales)
	run({title = "G", user = &mg, build = proc(user: rawptr, _: Page_Handle) -> View {
		mg := (^Mock_Gestures)(user)
		mg.canvas = state(canvas_create({
			on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {},
			on_pointer = proc(user: rawptr, kind: Pointer, x, y: f64) {
				mg := (^Mock_Gestures)(user)
				mg.pointers += 1
				mg.mods = modifiers()
			},
			on_scroll = proc(user: rawptr, dx, dy: f64) {
				mg := (^Mock_Gestures)(user)
				mg.source = canvas_scroll_source(handle_of(mg.canvas))
				mg.mods = modifiers()
			},
			on_scale = proc(user: rawptr, kind: Pointer, scale, vscale, fx, fy, rotation: f64) {
				mg := (^Mock_Gestures)(user)
				append(&mg.scales, kind)
				mg.scale = scale
				mg.rotation = rotation
			},
			user = mg,
		}))
		return mg.canvas.root
	}})
	h := mg.canvas
	canvas_pointer_notify(h, .Down, 1, 1, {.Ctrl})
	testing.expect_value(t, mg.mods, Modifiers{.Ctrl})
	testing.expect_value(t, modifiers(), Modifiers{})
	canvas_scale_notify(h, .Move, 2, 2, 0, 0) // no pinch began
	testing.expect_value(t, len(mg.scales), 0)
	canvas_scale_notify(h, .Down, 1, 1, 5, 5)
	canvas_pointer_notify(h, .Move, 2, 2) // held back
	canvas_scale_notify(h, .Move, 1.5, 1, 5, 5)
	canvas_scale_notify(h, .Up, 1.5, 1, 5, 5)
	canvas_pointer_notify(h, .Up, 3, 3)
	testing.expect_value(t, mg.pointers, 2)
	testing.expect(t, len(mg.scales) == 3 && mg.scales[0] == .Down && mg.scales[2] == .Up)
	testing.expect_value(t, mg.scale, 1.5)
	canvas_scroll_notify(h, 0, 4, {7, 8, true, true}, {.Shift})
	testing.expect_value(t, mg.source, Scroll_Source{7, 8, true, true})
	testing.expect_value(t, mg.mods, Modifiers{.Shift})
}

@(test)
test_view_set_hidden :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	@(static) l: Label_Handle
	run({title = "H", build = proc(user: rawptr, page: Page_Handle) -> View {
		l = label_create({text = "a"})
		return view(l)
	}})
	mock_log_clear()
	v := g_nav[0].root
	view_set_hidden(l, true)
	view_set_hidden(l, false)
	expect_log(t, fmt.tprintf("hide %s", mock_view_name(v)), fmt.tprintf("show %s", mock_view_name(v)))
}

// Polylines need two points; clips nest, a stray pop does nothing and what on_draw leaves pushed
// is popped after it.
@(test)
test_polyline_and_clips :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	h: ^Canvas_State
	run({title = "C", user = &h, build = proc(user: rawptr, _: Page_Handle) -> View {
		(^^Canvas_State)(user)^ = state(canvas_create({on_draw = proc(_: rawptr, p: ^Painter, w, h: f64) {
			clip_pop(p) // none pushed
			stroke_polyline(p, {{0, 0}}, {1, 0, 0, 1}) // one point
			clip_push(p, 0, 0, w, h)
			clip_push(p, 1, 2, 3, 4)
			stroke_polyline(p, {{0, 0}, {5, 5}, {10, 0}}, {1, 0, 0, 1}, 2)
			clip_pop(p)
			clip_push(p, 5, 5, 1, 1) // left pushed with the outer one
		}}))
		return (^^Canvas_State)(user)^.root
	}})
	mock_log_clear()
	canvas_draw_notify(h, nil, 100, 50)
	expect_log(t, "clip_push 0 0 100 50", "clip_push 1 2 3 4", "stroke_polyline 3 2", "clip_pop", "clip_push 5 5 1 1", "clip_pop", "clip_pop")
}

// Transforms nest with the clips: a pop of the wrong kind does nothing, and what on_draw leaves
// pushed is popped after it, innermost first.
@(test)
test_transforms_nest_with_clips :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	h: ^Canvas_State
	run({title = "C", user = &h, build = proc(user: rawptr, _: Page_Handle) -> View {
		(^^Canvas_State)(user)^ = state(canvas_create({on_draw = proc(_: rawptr, p: ^Painter, w, h: f64) {
			transform_pop(p) // none pushed
			clip_push(p, 0, 0, w, h)
			transform_push(p, 50, 25, 1)
			clip_pop(p) // the transform is inside
			transform_pop(p)
			transform_push(p, 1, 2, 0.5, -1)
			clip_push(p, 1, 1, 2, 2) // both left pushed
		}}))
		return (^^Canvas_State)(user)^.root
	}})
	mock_log_clear()
	canvas_draw_notify(h, nil, 100, 50)
	expect_log(t, "clip_push 0 0 100 50", "transform_push 50 25 1", "transform_pop", "transform_push 1 2 0.5 -1 1", "clip_push 1 1 2 2",
		"clip_pop", "transform_pop", "clip_pop")
}

// Alpha layers nest with the clips and transforms: a pop of the wrong kind does nothing, what
// on_draw leaves pushed is popped after it, and an image's alpha is logged below 1.
@(test)
test_alpha_layers_nest :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	h: ^Canvas_State
	run({title = "C", user = &h, build = proc(user: rawptr, _: Page_Handle) -> View {
		(^^Canvas_State)(user)^ = state(canvas_create({on_draw = proc(_: rawptr, p: ^Painter, w, h: f64) {
			alpha_pop(p) // none pushed
			alpha_push(p, 1.5) // clamped
			clip_push(p, 0, 0, w, h)
			alpha_pop(p) // the clip is inside
			clip_pop(p)
			alpha_pop(p)
			b := Bitmap{width = 1, height = 1}
			draw_image(p, &b, 0, 0, 2, 2, true, 0.5)
			draw_image(p, &b, 0, 0, 2, 2)
			draw_image(p, &b, 0, 0, 2, 2, true, 0) // nothing
			transform_push(p, 1, 1, 0)
			alpha_push(p, 0.25) // both left pushed
		}}))
		return (^^Canvas_State)(user)^.root
	}})
	mock_log_clear()
	canvas_draw_notify(h, nil, 100, 50)
	expect_log(t, "alpha_push 1", "clip_push 0 0 100 50", "clip_pop", "alpha_pop", "draw_image 0 0 2 2 0.5", "draw_image 0 0 2 2",
		"transform_push 1 1 0", "alpha_push 0.25", "alpha_pop", "transform_pop")
}

// A zoom and a rotation reported as two gestures make one pinch: Down with the first, Up with the
// last, the rotation since the pinch began.
@(test)
test_pinch_parts :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mg: Mock_Gestures
	defer delete(mg.scales)
	run({title = "C", user = &mg, build = proc(user: rawptr, _: Page_Handle) -> View {
		mg := (^Mock_Gestures)(user)
		mg.canvas = state(canvas_create({on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {},
			on_scale = proc(user: rawptr, kind: Pointer, scale, vscale, fx, fy, rotation: f64) {
				mg := (^Mock_Gestures)(user)
				append(&mg.scales, kind)
				mg.scale = scale
				mg.rotation = rotation
			},
			user = mg,
		}))
		return mg.canvas.root
	}})
	h := mg.canvas
	canvas_pinch_part(h, PINCH_ROTATE, .Down, 5, 5)
	h.pinch.rotation = 30
	canvas_pinch_part(h, PINCH_ROTATE, .Move, 5, 5)
	canvas_pinch_part(h, PINCH_ZOOM, .Down, 5, 5) // joins the pinch
	h.pinch.scale = 2
	canvas_pinch_part(h, PINCH_ZOOM, .Move, 5, 5)
	canvas_pinch_part(h, PINCH_ROTATE, .Up, 5, 5) // the zoom still runs
	canvas_pinch_part(h, PINCH_ZOOM, .Up, 5, 5)
	testing.expect_value(t, len(mg.scales), 4)
	testing.expect(t, mg.scales[0] == .Down && mg.scales[1] == .Move && mg.scales[3] == .Up)
	testing.expect_value(t, mg.scale, 2)
	testing.expect_value(t, mg.rotation, 30)
	testing.expect(t, !h.scaling)
}

// Polygons need three points.
@(test)
test_fill_polygon :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	h: ^Canvas_State
	run({title = "P", user = &h, build = proc(user: rawptr, _: Page_Handle) -> View {
		(^^Canvas_State)(user)^ = state(canvas_create({on_draw = proc(_: rawptr, p: ^Painter, w, h: f64) {
			fill_polygon(p, {{0, 0}, {5, 5}}, {1, 0, 0, 1}) // two points
			fill_polygon(p, {{0, 0}, {5, 5}, {10, 0}}, {1, 0, 0, 1})
		}}))
		return (^^Canvas_State)(user)^.root
	}})
	mock_log_clear()
	canvas_draw_notify(h, nil, 100, 50)
	expect_log(t, "fill_polygon 3")
}

// Rotated text keeps its origin and angle.
@(test)
test_draw_text_rotated :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	h: ^Canvas_State
	run({title = "R", user = &h, build = proc(user: rawptr, _: Page_Handle) -> View {
		(^^Canvas_State)(user)^ = state(canvas_create({on_draw = proc(_: rawptr, p: ^Painter, w, h: f64) {
			draw_text_rotated(p, "Y", 3, 40, -1.5)
		}}))
		return (^^Canvas_State)(user)^.root
	}})
	mock_log_clear()
	canvas_draw_notify(h, nil, 100, 50)
	expect_log(t, "draw_text_rotated Y 3 40 -1.5")
}

// Canvas.frame_rate: of the screen's frames every n-th is drawn, the n nearest to the rate, evenly.
@(test)
test_canvas_frame_rate :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	c: Canvas_Handle
	run({title = "R", user = &c, build = proc(user: rawptr, _: Page_Handle) -> View {
		c := (^Canvas_Handle)(user)
		c^ = canvas_create({frame_rate = 30, on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {}})
		return view(c^)
	}})
	h := state(c)
	testing.expect_value(t, h.canvas.frame_rate, 30)

	now := 1000.0
	cases := [][3]f64{{60, 30, 2}, {60, 0, 1}, {60, 60, 1}, {60, 120, 1}, {60, 20, 3}, {120, 30, 4}, {120, 60, 2}, {144, 30, 5}, {59.94, 60, 1}}
	for v in cases {
		canvas_set_frame_rate(c, v[1])
		canvas_frame_due(h, now) // the last rate's
		last, drawn := -1, 0
		for i in 0 ..< 60 {
			now += 1 / v[0] + (i % 2 == 0 ? 0.0005 : -0.0005) // never quite even
			if !canvas_frame_due(h, now) do continue
			if last >= 0 do testing.expectf(t, i - last == int(v[2]), "%v Hz at %v: %v frames apart", v[0], v[1], i - last)
			last = i
			drawn += 1
		}
		testing.expectf(t, drawn >= 60 / int(v[2]) - 1, "%v Hz at %v: %v drawn", v[0], v[1], drawn)
	}

	canvas_set_frame_rate(c, 30)
	testing.expect(t, canvas_frame_due(h, now + 10)) // after a rest at once
	testing.expect(t, canvas_frame_due(h, 0)) // a clock that went round
	testing.expect(t, !canvas_frame_due(h, 0.016))
	testing.expect(t, canvas_frame_due(h, 0.033))
}

Mock_Key :: struct {
	key:  Key,
	down: bool,
	mods: Modifiers,
}

Mock_Keys :: struct {
	canvas: ^Canvas_State,
	plain:  ^Canvas_State, // no on_key
	keys:   [dynamic]Mock_Key,
}

// on_key: downs (repeats too) and their ups, handled or not as the app says; an up without its
// down is dropped; a lost focus sends the ups; canvas_focus only for a canvas with on_key.
@(test)
test_canvas_keys :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mk: Mock_Keys
	defer delete(mk.keys)
	run({title = "K", user = &mk, build = proc(user: rawptr, _: Page_Handle) -> View {
		mk := (^Mock_Keys)(user)
		mk.canvas = state(canvas_create({
			on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {},
			on_key = proc(user: rawptr, key: Key, down: bool) -> bool {
				append(&(^Mock_Keys)(user).keys, Mock_Key{key, down, modifiers()})
				return key != .Tab
			},
			user = mk,
		}))
		mk.plain = state(canvas_create({on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {}}))
		return mk.canvas.root
	}})
	mock_log_clear()
	canvas_focus(handle_of(mk.canvas))
	canvas_focus(handle_of(mk.plain))
	expect_log(t, "canvas_focus")

	testing.expect(t, canvas_key_notify(mk.canvas, .Left, true, {.Shift}))
	testing.expect(t, canvas_key_notify(mk.canvas, .Left, true)) // a repeat
	testing.expect(t, canvas_key_notify(mk.canvas, .Left, false))
	testing.expect(t, !canvas_key_notify(mk.canvas, .Right, false)) // its down went elsewhere
	testing.expect(t, !canvas_key_notify(mk.canvas, .Tab, true)) // not handled
	testing.expect(t, canvas_key_notify(mk.canvas, .Up, true))
	canvas_key_blur(mk.canvas) // in Key order
	testing.expect(t, !canvas_key_notify(mk.plain, .Left, true))
	testing.expect_value(t, g_callback_depth, 0)
	testing.expect_value(t, modifiers(), Modifiers{})
	want := []Mock_Key{{.Left, true, {.Shift}}, {.Left, true, {}}, {.Left, false, {}}, {.Tab, true, {}},
		{.Up, true, {}}, {.Up, false, {}}, {.Tab, false, {}}}
	testing.expect_value(t, len(mk.keys), len(want))
	for w, i in want do if i < len(mk.keys) do testing.expect_value(t, mk.keys[i], w)
	testing.expect_value(t, mk.canvas.keys, bit_set[Key]{})
}
