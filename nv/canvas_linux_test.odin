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
