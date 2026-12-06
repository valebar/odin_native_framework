#+private
package nv

// Mouse cursors, after Flutter's MouseRegion: the canvas areas auto_region gives a cursor, kept
// with the tooltip areas (Tip_Canvas), the topmost one under the mouse (a later .Barrier hides the
// ones under it) or the canvas's canvas_set_cursor override. The desktop backends report every
// mouse move over a canvas, held button or not (canvas_cursor_notify), and the leave; the core
// tells them a change (g_backend.canvas_cursor). None on iOS and Android.

g_cursor: struct {
	h:    ^Canvas_Handle, // the canvas under the mouse, nil when none
	x, y: f64,
	now:  Cursor,         // what the backend was last told for h
}

// The cursor at (x, y) in h's points: the override, else the topmost area's.
cursor_at :: proc(h: ^Canvas_Handle, x, y: f64) -> Cursor {
	if h.cursor != .Default do return h.cursor
	t := h.tips
	if t == nil do return .Default
	#reverse for it in t.items {
		if !auto_inside(x, y, it.rect) do continue
		if it.barrier do return .Default
		if it.cursor != .Default do return it.cursor
	}
	return .Default
}

// Called by the desktop backends for a mouse move over h (a held button's too, inside or not while
// the canvas has the mouse), and with `inside` false when it left.
canvas_cursor_notify :: proc(h: ^Canvas_Handle, x, y: f64, inside := true) {
	if !inside || !scope_live(h.scope) {
		if g_cursor.h == h do cursor_leave()
		return
	}
	if g_cursor.h != h {
		cursor_leave()
		g_cursor.h, g_cursor.now = h, .Default
	}
	g_cursor.x, g_cursor.y = x, y
	cursor_update()
}

// The cursor for the mouse's last place, to the backend when it changed.
cursor_update :: proc() {
	h := g_cursor.h
	if h == nil do return
	c := cursor_at(h, g_cursor.x, g_cursor.y)
	if c == g_cursor.now do return
	g_cursor.now = c
	g_backend.canvas_cursor(h, c, true)
}

// The mouse left the canvas it was over (or a page or dialog came or went): the platform's again.
cursor_leave :: proc() {
	h := g_cursor.h
	if h == nil do return
	g_cursor.h = nil
	if g_cursor.now == .Default do return
	g_cursor.now = .Default
	g_backend.canvas_cursor(h, .Default, false)
}

// What h shows now, for a backend the platform asks (macOS cursorUpdate:, Windows WM_SETCURSOR).
canvas_cursor_now :: proc(h: ^Canvas_Handle) -> Cursor {
	return g_cursor.h == h ? g_cursor.now : .Default
}
