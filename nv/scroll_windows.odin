#+build windows
#+private
package nv

// Windows Scroll backend: Win32 has no scrolling holder, so an "NVScroll" window with WS_VSCROLL
// holds a content window (an NVFlex holder) at minus the position: the scroll bar, the wheel
// (SCROLL_LINE points a notch, as a canvas's) and the keyboard's bar commands move it. The bar
// shows only when the content is taller; the core lays the child out that much narrower then
// (_scroll_bar_width).

import win "core:sys/windows"

@(private) CLASS_SCROLL :: "NVScroll"

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_SCROLL), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN | win.WS_VSCROLL,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, nil)
	win.ShowScrollBar(wnd, win.SB_VERT, false)
	theme_control(wnd) // a dark bar in dark mode
	content := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_FLEX), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, wnd, nil, g_windows.hinstance, nil)
	win.SetParent(win.HWND(h.scroll.child), content)
	win.SetWindowLongPtrW(wnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(h)))
	h.native = rawptr(content)
	h.root = View(wnd)
}

@(private)
_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	wnd := win.HWND(h.root)
	scroll_sync(wnd, h, .Offset in parts ? px(h.offset) : scroll_pos(wnd))
}

@(private)
_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	return dp(scroll_pos(win.HWND(h.root)))
}

@(private)
_scroll_bar_width :: proc() -> f64 {
	return dp(win.GetSystemMetricsForDpi(win.SM_CXVSCROLL, g_windows.dpi))
}

@(private = "file")
scroll_pos :: proc "contextless" (wnd: win.HWND) -> i32 {
	si := win.SCROLLINFO{cbSize = size_of(win.SCROLLINFO), fMask = win.SIF_POS}
	win.GetScrollInfo(wnd, win.SB_VERT, &si)
	return si.nPos
}

// The bar's range and page, the position clamped to them, and the content window there.
@(private = "file")
scroll_sync :: proc(wnd: win.HWND, h: ^Scroll_State, want: i32) {
	cw, ch := px(h.content.x), px(h.content.y)
	vh := window_size(wnd).y
	fits := h.content.y <= h.viewport.y // the core's call, not the px one: it narrowed the child only for a bar
	pos := fits ? 0 : clamp(want, 0, max(ch - vh, 0))
	si := win.SCROLLINFO{cbSize = size_of(win.SCROLLINFO), fMask = win.SIF_RANGE | win.SIF_PAGE | win.SIF_POS, nMax = fits ? 0 : max(ch - 1, 0), nPage = fits ? 1 : u32(max(vh, 0)), nPos = pos}
	win.SetScrollInfo(wnd, win.SB_VERT, &si, true) // shows the bar only while the page is less than the range
	win.SetWindowPos(win.HWND(h.native), nil, 0, -pos, cw, ch, win.SWP_NOZORDER | win.SWP_NOACTIVATE)
}

@(private)
scroll_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	context = g_windows.ctx
	h := (^Scroll_State)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
	if h == nil do return holder_proc(hwnd, msg, wparam, lparam)
	switch msg {
	case win.WM_SIZE:
		scroll_sync(hwnd, h, scroll_pos(hwnd))
		return 0
	case win.WM_VSCROLL:
		si := win.SCROLLINFO{cbSize = size_of(win.SCROLLINFO), fMask = win.SIF_ALL}
		win.GetScrollInfo(hwnd, win.SB_VERT, &si)
		pos := si.nPos
		line := px(SCROLL_LINE)
		switch win.LOWORD(wparam) {
		case win.SB_LINEUP:       pos -= line
		case win.SB_LINEDOWN:     pos += line
		case win.SB_PAGEUP:       pos -= max(i32(si.nPage) - line, line)
		case win.SB_PAGEDOWN:     pos += max(i32(si.nPage) - line, line)
		case win.SB_THUMBTRACK, win.SB_THUMBPOSITION: pos = si.nTrackPos
		case win.SB_TOP:          pos = 0
		case win.SB_BOTTOM:       pos = si.nMax
		}
		if pos != si.nPos do scroll_sync(hwnd, h, pos)
		return 0
	case win.WM_MOUSEWHEEL:
		// At an end (or with nothing to scroll) the parent gets it: an outer Scroll.
		old := scroll_pos(hwnd)
		scroll_sync(hwnd, h, old - i32(f64(win.GET_WHEEL_DELTA_WPARAM(wparam)) / 120 * f64(px(SCROLL_LINE))))
		if scroll_pos(hwnd) != old do return 0
	}
	return holder_proc(hwnd, msg, wparam, lparam)
}
