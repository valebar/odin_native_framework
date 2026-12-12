#+build windows
#+private
package nv

// The core's layout on Win32: a view's frame is its window's position in its parent's client
// area (px edges rounded from dp), set with SetWindowPos; the windows that hold others (Row /
// Column, Container, Layout, the overlays, a page's host) no longer lay out on WM_SIZE. A dialog
// body and a bar view are sized by their parents (dialog_windows.odin, nav_windows.odin).

import "core:math"
import win "core:sys/windows"

_view_place :: proc(v: View, r: Rect) {
	if dialog_body_place(v, r) || nav_bar_view_place(v, r) do return
	x, y, w, h := px_rect(r)
	win.SetWindowPos(win.HWND(v), nil, x, y, w, h, win.SWP_NOZORDER | win.SWP_NOACTIVATE)
}

// The natural size (measure: text extents, ideal button sizes, the FAB and the tab bar).
_view_measure :: proc(v: View) -> [2]f64 {
	m := measure(win.HWND(v))
	return {dp(m.x), dp(m.y)}
}

// A frame in px, each edge rounded (a half up whatever the float noise).
px_rect :: proc "contextless" (r: Rect) -> (x, y, w, h: i32) {
	scale := f64(g_windows.dpi) / 96
	snap :: proc "contextless" (v: f64) -> i32 { return i32(math.floor(v + 0.5 + 1e-6)) }
	x, y = snap(r.x * scale), snap(r.y * scale)
	return x, y, snap((r.x + r.w) * scale) - x, snap((r.y + r.h) * scale) - y
}


// A window that only holds others (Row / Column, Layout, a page's host): it colours its labels and
// buttons and erases with the page background or a container's fill.
holder_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	context = g_windows.ctx
	switch msg {
	case win.WM_CTLCOLORSTATIC:
		return ctlcolor_static(wparam, lparam)
	case win.WM_CTLCOLORBTN:
		return ctlcolor_button(lparam)
	case win.WM_ERASEBKGND: // no class brush
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_NCHITTEST:
		if in_tap_row(hwnd) do return win.HTTRANSPARENT
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// The client size of a window in px.
window_size :: proc "contextless" (hwnd: win.HWND) -> [2]i32 {
	rc: win.RECT
	win.GetClientRect(hwnd, &rc)
	return {rc.right, rc.bottom}
}
