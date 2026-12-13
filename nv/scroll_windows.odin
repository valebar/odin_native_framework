#+build windows
#+private
package nv

// Windows Scroll backend: Win32 has no scrolling holder, so an "NVScroll" window with WS_VSCROLL
// holds a content window (an NVFlex holder) at minus the position: the scroll bar, the wheel
// (SCROLL_LINE points a notch, as a canvas's) and the keyboard's bar commands move it. The bar
// shows only when the content is taller; the core lays the child out that much narrower then
// (_scroll_bar_width). With on_refresh the loop's scroll_pull_filter follows a touch that went down
// in it with the content at the top.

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

// As a closed dialog's card: old is hidden now and destroyed by WM_NV_DESTROY (the swap may run in
// one of its messages), which then retires its scope.
_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	o := win.HWND(old)
	if f := win.GetFocus(); f == o || win.IsChild(o, f) do win.SetFocus(g_windows.parking)
	win.ShowWindow(o, win.SW_HIDE)
	win.SetParent(win.HWND(h.scroll.child), win.HWND(h.native))
	win.PostMessageW(g_windows.root, WM_NV_DESTROY, win.WPARAM(uintptr(old_scope)), win.LPARAM(uintptr(o)))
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

// The touch a pull may come from: pointer messages are posted to the window under the finger, so
// the loop (dispatch_message) looks at them first. A touch that went down inside a Scroll with
// on_refresh at its top and moves down past PULL_SLOP is the pull's from then on: the press it
// began lets go (ReleaseCapture: a row or a button gets WM_CAPTURECHANGED, no click) and the rest
// of it, every finger's, never reaches a window. As Android's SwipeRefreshLayout it follows the
// newest finger, and one left when that lifts, without a jump (`y` moves along).
@(private = "file") PULL_FINGERS :: 5
@(private = "file") g_pull: struct {
	h:       ^Scroll_State,
	wnd:     win.HWND,
	active:  u32,
	y:       i32, // screen pixels where the followed finger would have gone down
	pulling: bool,
	fingers: [PULL_FINGERS]struct{id: u32, y: i32, down: bool}, // the touch's, where each is now
}

@(private = "file") POINTER_MESSAGE_FLAG_CANCELED :: 0x8000 // in HIWORD(wParam)

@(private = "file")
pull_finger :: proc(id: u32) -> ^struct{id: u32, y: i32, down: bool} {
	for &f in g_pull.fingers do if f.down && f.id == id do return &f
	return nil
}

// Follows finger `id` (now at y) from here on, the distance so far kept.
@(private = "file")
pull_follow :: proc(id: u32, y: i32) {
	if f := pull_finger(g_pull.active); f != nil do g_pull.y += y - f.y
	g_pull.active = id
}

// True when the message was the pull's: not dispatched.
@(private)
scroll_pull_filter :: proc(msg: ^win.MSG) -> bool {
	if msg.message != win.WM_POINTERDOWN && msg.message != win.WM_POINTERUPDATE && msg.message != win.WM_POINTERUP do return false
	id := u32(win.LOWORD(msg.wParam))
	y := win.GET_Y_LPARAM(msg.lParam)
	if g_pull.h != nil && !win.IsWindow(g_pull.wnd) do g_pull = {}
	if msg.message == win.WM_POINTERDOWN {
		kind: win.POINTER_INPUT_TYPE
		if !GetPointerType(id, &kind) || kind != .PT_TOUCH do return false
		if g_pull.h != nil { // another finger of the touch
			pull_follow(id, y)
			for &f in g_pull.fingers do if !f.down {
				f = {id, y, true}
				break
			}
			return g_pull.pulling
		}
		for w := msg.hwnd; w != nil; w = win.GetParent(w) {
			if !class_is(w, CLASS_SCROLL) do continue
			h := (^Scroll_State)(uintptr(win.GetWindowLongPtrW(w, win.GWLP_USERDATA)))
			if h != nil && h.scroll.on_refresh != nil && scroll_pos(w) == 0 {
				g_pull = {h = h, wnd = w, active = id, y = y}
				g_pull.fingers[0] = {id, y, true}
			}
			break
		}
		return false
	}
	f := g_pull.h != nil ? pull_finger(id) : nil
	if f == nil do return false
	h := g_pull.h
	if msg.message == win.WM_POINTERUP {
		f.down = false
		pulling := g_pull.pulling
		canceled := win.HIWORD(msg.wParam) & POINTER_MESSAGE_FLAG_CANCELED != 0
		if id == g_pull.active && !canceled {
			for o in g_pull.fingers do if o.down { // the one left goes on
				g_pull.y += o.y - y
				g_pull.active = o.id
				return pulling
			}
		}
		if id != g_pull.active && !canceled do return pulling
		dy := dp(y - g_pull.y)
		g_pull = {}
		if pulling do scroll_pull_notify(h, canceled ? .Cancel : .Up, dy)
		return pulling
	}
	f.y = y
	if id != g_pull.active do return g_pull.pulling
	dy := dp(y - g_pull.y)
	if !g_pull.pulling {
		if dy < 0 do g_pull = {} // going up: the Scroll's
		if dy <= PULL_SLOP || scroll_pos(g_pull.wnd) != 0 do return false
		g_pull.pulling = true
		win.ReleaseCapture()
	}
	scroll_pull_notify(h, .Move, dy)
	return true
}
