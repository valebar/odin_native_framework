#+build windows
#+private
package nv

// Win32 cursors: the canvas answers WM_SETCURSOR (a move over it without the capture) with its
// cursor; while it holds the capture (a drag) WM_MOUSEMOVE sets it, and a change sets it at once.
// IDC_* as Flutter's Windows engine maps them: no grab cursors there, so grab and grabbing are the arrow.

import win "core:sys/windows"

win_cursor :: proc "contextless" (c: Cursor) -> win.HCURSOR {
	id := win._IDC_ARROW
	switch c {
	case .Default, .Grab, .Grabbing: id = win._IDC_ARROW
	case .Click:                     id = win._IDC_HAND
	case .Text:                      id = win._IDC_IBEAM
	case .Resize_Column:             id = win._IDC_SIZEWE
	case .Resize_Row:                id = win._IDC_SIZENS
	case .Forbidden:                 id = win._IDC_NO
	}
	return win.LoadCursorW(nil, win.LPCWSTR(id))
}

// Left: the window under the mouse sets its own. A stale hover (hidden, no WM_MOUSELEAVE) sets nothing.
_canvas_cursor :: proc(h: ^Canvas_Handle, c: Cursor, over: bool) {
	if !over do return
	hwnd := win.HWND(h.view)
	if win.GetCapture() != hwnd {
		pt: win.POINT
		win.GetCursorPos(&pt)
		if WindowFromPoint(pt) != hwnd do return
	}
	win.SetCursor(win_cursor(c))
}

// WM_SETCURSOR over the client area: the cursor at the mouse.
canvas_set_cursor_msg :: proc(hwnd: win.HWND, h: ^Canvas_Handle) {
	pt: win.POINT
	win.GetCursorPos(&pt)
	win.ScreenToClient(hwnd, &pt)
	canvas_cursor_notify(h, dp(pt.x), dp(pt.y))
	win.SetCursor(win_cursor(canvas_cursor_now(h)))
}
