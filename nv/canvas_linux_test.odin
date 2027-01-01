#+build-project-name nv
#+build linux:default
package nv

import "core:testing"

// cairo's stroke_trace in runs covers what one stroked path does: the same pixels within the
// joints' butt ends, nothing missing at a joint.
@(test)
test_cairo_trace_runs :: proc(t: ^testing.T) {
	W, H :: 200, 100
	Trace :: struct {
		pts:  [dynamic][2]f64,
		runs: bool,
	}
	tr: Trace
	defer delete(tr.pts)
	for i in 0 ..< 4 * TRACE_RUN + 5 do append(&tr.pts, [2]f64{10 + f64(i) * 1.3, i % 2 == 0 ? 20 : 80})
	render :: proc(tr: ^Trace) -> []u8 {
		out := make([]u8, W * H * 4)
		_render_offscreen(W, H, proc(user: rawptr, p: ^Painter) {
			tr := (^Trace)(user)
			if tr.runs do _stroke_trace_linux(p, tr.pts[:], {1, 1, 1, 1}, 1)
			else do _stroke_polyline(p, tr.pts[:], {1, 1, 1, 1}, 1)
		}, tr, out)
		return out
	}
	one := render(&tr)
	defer delete(one)
	tr.runs = true
	runs := render(&tr)
	defer delete(runs)
	painted, differ := 0, 0
	for i := 3; i < len(one); i += 4 {
		if one[i] > 0 do painted += 1
		if abs(int(one[i]) - int(runs[i])) > 64 do differ += 1
	}
	testing.expect(t, painted > 1000, "the trace drew")
	testing.expectf(t, differ * 50 < painted, "%d of %d pixels differ", differ, painted)
	// Each joint's point is drawn.
	for s := TRACE_RUN; s < len(tr.pts) - 1; s += TRACE_RUN {
		x, y := int(tr.pts[s].x), int(tr.pts[s].y)
		testing.expectf(t, runs[(y * W + x) * 4 + 3] > 0, "joint %d at %v drawn", s, tr.pts[s])
	}
}

// cairo's spaced text: the measure adds the spacing per character, the line height sets the box,
// and the drawn glyphs move by the spacing before them.
@(test)
test_cairo_spaced_text :: proc(t: ^testing.T) {
	plain := Text_Style{size = 20, color = {1, 1, 1, 1}}
	spaced := plain
	spaced.letter_spacing = 10
	spaced.line_height = 2
	pw, ph := _text_size("lll", plain)
	sw, sh := _text_size("lll", spaced)
	testing.expect_value(t, sw, pw + 30)
	testing.expect_value(t, sh, 40)
	testing.expect(t, ph > 0 && ph != sh)
	W, H :: 120, 60
	right :: proc(style: Text_Style) -> int {
		out := make([]u8, W * H * 4, context.temp_allocator)
		s := style
		_render_offscreen(W, H, proc(user: rawptr, p: ^Painter) { _draw_text(p, "lll", 0, 0, (^Text_Style)(user)^) }, &s, out)
		last := -1
		for i := 3; i < len(out); i += 4 do if out[i] > 0 do last = max(last, (i / 4) % W)
		return last
	}
	a, b := right(plain), right(spaced)
	testing.expectf(t, a > 0 && abs(b - a - 20) <= 1, "the last glyph moved by two spacings: %d → %d", a, b)
}

when NV_GTK == 4 {

// A direct canvas's surface lies on whole pixels, covers the canvas and stays in the window.
@(test)
test_direct_span :: proc(t: ^testing.T) {
	a, n, px, from, to := direct_span(47, 932, 0, 960, 1.5)
	testing.expect_value(t, [5]i32{a, n, px, from, to}, [5]i32{46, 886, 1329, 1, 1329})
	a, n, px, from, to = direct_span(0, 2560, 0, 2560, 1.5)
	testing.expect_value(t, [5]i32{a, n, px, from, to}, [5]i32{0, 2560, 3840, 0, 3840})
	a, n, _, _, _ = direct_span(25, 1002, 25, 1002, 1.25) // a shadow around the window: not into it
	testing.expect_value(t, [2]i32{a, n}, [2]i32{25, 977})
	a, n, px, _, _ = direct_span(49, 101, 0, 200, 1.2) // a whole pixel every five points
	testing.expect_value(t, [3]i32{a, n, px}, [3]i32{45, 60, 72})
	for scale in ([]f64{1, 1.25, 1.5, 1.75, 2, 2.4}) do for lo in i32(0) ..< 9 do for hi in i32(20) ..< 29 {
		a, n, px, from, to = direct_span(lo, hi, 0, 28, scale)
		testing.expectf(t, a >= 0 && a <= lo && a + n >= hi && a + n <= 28, "%v..%v at %v: %v + %v", lo, hi, scale, a, n)
		testing.expectf(t, from >= 0 && from < to && to <= px, "%v..%v at %v: %v..%v of %v", lo, hi, scale, from, to, px)
	}
}

} // when NV_GTK == 4
