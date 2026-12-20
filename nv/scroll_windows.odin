#+build windows
#+private
package nv

// Windows Scroll backend: Win32 has no scrolling holder, so an "NVScroll" window with WS_VSCROLL
// holds a content window (an NVFlex holder) at minus the position: the scroll bar, the wheel
// (SCROLL_LINE points a notch, as a canvas's) and the keyboard's bar commands move it. The bar
// shows only when the content is taller; the core lays the child out that much narrower then
// (_scroll_bar_width). With on_refresh the loop's scroll_pull_filter follows a touch that went down
// in it with the content at the top. scroll_sync reports every move of the position
// (scroll_scrolled); the loop's scroll_press_filter gives barrier and hdrag the presses over the
// windows inside, and WM_MOUSEHWHEEL that reaches it (DefWindowProc hands it up) goes to hwheel.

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
	_holder_remove(View(h.native), old, old_scope)
	_holder_add(View(h.native), h.scroll.child)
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

// The bar's range and page, the position clamped to them, and the content window there. A
// position that moved is reported last (scroll_scrolled may lay out and sync again); true then.
@(private = "file")
scroll_sync :: proc(wnd: win.HWND, h: ^Scroll_State, want: i32) -> bool {
	old := scroll_pos(wnd)
	cw, ch := px(h.content.x), px(h.content.y)
	vh := window_size(wnd).y
	fits := h.content.y <= h.viewport.y // the core's call, not the px one: it narrowed the child only for a bar
	pos := fits ? 0 : clamp(want, 0, max(ch - vh, 0))
	si := win.SCROLLINFO{cbSize = size_of(win.SCROLLINFO), fMask = win.SIF_RANGE | win.SIF_PAGE | win.SIF_POS, nMax = fits ? 0 : max(ch - 1, 0), nPage = fits ? 1 : u32(max(vh, 0)), nPos = pos}
	win.SetScrollInfo(wnd, win.SB_VERT, &si, true) // shows the bar only while the page is less than the range
	win.SetWindowPos(win.HWND(h.native), nil, 0, -pos, cw, ch, win.SWP_NOZORDER | win.SWP_NOACTIVATE)
	if scroll_pos(wnd) == old do return false
	scroll_scrolled(h)
	return true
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
		if scroll_sync(hwnd, h, scroll_pos(hwnd) - i32(f64(win.GET_WHEEL_DELTA_WPARAM(wparam)) / 120 * f64(px(SCROLL_LINE)))) do return 0
	case win.WM_MOUSEHWHEEL:
		// A wheel's or a touchpad's sideways scroll, positive to the right (a canvas's dx); not
		// taken, the parent gets it.
		if h.scroll.hwheel == nil do break
		p, inside := scroll_client(hwnd, {win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)})
		if inside && scroll_hwheel_notify(h, dp(p.x), dp(p.y), f64(win.GET_WHEEL_DELTA_WPARAM(wparam)) / 120 * SCROLL_LINE) do return 0
	case win.WM_CAPTURECHANGED: // the mouse drag hdrag took lost the capture (it lets go itself first)
		if g_press.taken && !g_press.touch && g_press.wnd == hwnd {
			g_press = {}
			scroll_press(h, .Cancel, 0, 0)
		}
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
		if g_press.touch && g_press.id == id do g_press = {} // not hdrag's
		win.ReleaseCapture()
	}
	scroll_pull_notify(h, .Move, dy)
	return true
}

// Scroll.barrier and .hdrag see presses in the loop (dispatch_message), before the window under
// them. A left button's down (a touch's or a pen's too: Windows makes one) asks each Scroll around
// it with a barrier, innermost first; a swallowed one is not dispatched, nor its up. A mouse's
// press, or a touch's or a pen's followed by its pointer messages as the pull's, that goes
// sideways first asks the innermost Scroll around it with hdrag; taken, the press under it lets go
// (the mouse is captured to the Scroll, a touch's capture is released) and the rest of it is the
// drag's: the mouse's moves and up come to the Scroll, a touch's never reach a window.
@(private = "file") POINTER_MESSAGE_FLAG_PRIMARY :: 0x2000 // in HIWORD(wParam)
@(private = "file") MI_WP_SIGNATURE :: 0xFF515700 // GetMessageExtraInfo of a mouse message from a touch or a pen

// The press hdrag watches (scroll_press): the Scroll's, until it is the platform's.
@(private = "file") g_press: struct {
	h:     ^Scroll_State, // nil: none
	wnd:   win.HWND,
	touch: bool, // a touch or a pen, pointer `id`; else the mouse
	id:    u32,
	taken: bool, // by hdrag
}
@(private = "file") g_press_up: bool // the left button's next up is a swallowed press's

// True when the message was the barrier's or the drag's: not dispatched.
@(private)
scroll_press_filter :: proc(msg: ^win.MSG) -> bool {
	if g_press.h != nil && !win.IsWindow(g_press.wnd) do g_press = {}
	if g_press.taken && g_press.touch && msg.message >= win.WM_MOUSEFIRST && msg.message <= win.WM_MOUSELAST && mouse_from_pointer() do return true // the drag's touch, as mouse input
	switch msg.message {
	case win.WM_LBUTTONDOWN, win.WM_LBUTTONDBLCLK:
		g_press_up = false
		if g_press.taken do return false
		from_pointer := mouse_from_pointer() // before the app's code runs
		at := msg_screen_point(msg)
		for w, h := scroll_around(msg.hwnd); h != nil; w, h = scroll_around(win.GetParent(w)) {
			if h.scroll.barrier == nil do continue
			p, inside := scroll_client(w, at)
			if inside && scroll_press_barrier(h, dp(p.x), dp(p.y)) {
				g_press, g_press_up = {}, true
				return true
			}
		}
		if !from_pointer do press_watch(msg.hwnd, at, false, 0) // else its pointer messages are followed
	case win.WM_MOUSEMOVE:
		if g_press.h == nil || g_press.touch || mouse_from_pointer() do return false
		at := msg_screen_point(msg)
		if msg.wParam & win.MK_LBUTTON == 0 { // let go where nv didn't see it
			press_end(at, .Cancel)
			return false
		}
		return press_move(at)
	case win.WM_LBUTTONUP:
		if g_press_up {
			g_press_up = false
			return true
		}
		if g_press.h == nil || g_press.touch || mouse_from_pointer() do return false
		at := msg_screen_point(msg)
		return press_end(at, .Up)
	case win.WM_POINTERDOWN:
		if g_press.taken || win.HIWORD(msg.wParam) & POINTER_MESSAGE_FLAG_PRIMARY == 0 do return false
		id := u32(win.LOWORD(msg.wParam))
		kind: win.POINTER_INPUT_TYPE
		if !GetPointerType(id, &kind) || (kind != .PT_TOUCH && kind != .PT_PEN) do return false
		press_watch(msg.hwnd, msg_screen_point(msg), true, id)
	case win.WM_POINTERUPDATE, win.WM_POINTERUP:
		if g_press.h == nil || !g_press.touch || u32(win.LOWORD(msg.wParam)) != g_press.id do return false
		at := msg_screen_point(msg)
		if msg.message == win.WM_POINTERUPDATE do return press_move(at)
		return press_end(at, win.HIWORD(msg.wParam) & POINTER_MESSAGE_FLAG_CANCELED != 0 ? .Cancel : .Up)
	}
	return false
}

// A mouse or pointer message's point in screen px (a mouse message's lParam is in client px).
@(private = "file")
msg_screen_point :: proc(msg: ^win.MSG) -> win.POINT {
	at := win.POINT{win.GET_X_LPARAM(msg.lParam), win.GET_Y_LPARAM(msg.lParam)}
	if msg.message >= win.WM_MOUSEFIRST && msg.message <= win.WM_MOUSELAST do win.ClientToScreen(msg.hwnd, &at)
	return at
}

// The message being dispatched is a mouse message Windows made from a touch or a pen.
@(private = "file")
mouse_from_pointer :: proc "contextless" () -> bool {
	return u64(win.GetMessageExtraInfo()) & 0xFFFFFF00 == MI_WP_SIGNATURE
}

// A press went down at `at` (screen px): the innermost Scroll around `hwnd` with hdrag whose
// viewport holds it watches it (its barrier was asked at the left button's down).
@(private = "file")
press_watch :: proc(hwnd: win.HWND, at: win.POINT, touch: bool, id: u32) {
	g_press = {}
	w, h := scroll_hdrag_at(hwnd, at)
	if h == nil do return
	p, _ := scroll_client(w, at)
	if scroll_press(h, .Down, dp(p.x), dp(p.y), barrier = false) == .Watch do g_press = {h = h, wnd = w, touch = touch, id = id}
}

// The followed press moved to `at` (screen px); true: hdrag's, not dispatched.
@(private = "file")
press_move :: proc(at: win.POINT) -> bool {
	h, wnd := g_press.h, g_press.wnd
	p, _ := scroll_client(wnd, at)
	switch scroll_press(h, .Move, dp(p.x), dp(p.y)) {
	case .Pass:
		g_press = {}
	case .Take:
		if !win.IsWindow(wnd) || g_press.h != h { // gone with its page
			g_press = {}
			return false
		}
		g_press.taken = true
		if g_press.touch {
			if g_pull.h != nil && pull_finger(g_press.id) != nil do g_pull = {} // not the pull's
			win.ReleaseCapture() // the press under it lets go: no click
		} else {
			win.SetCapture(wnd) // the window under it loses it (WM_CAPTURECHANGED): no click
		}
		return true
	case .Held, .Swallow:
		return true
	case .Watch:
	}
	return false
}

// The followed press ended at `at` (screen px); true: the drag's end, not dispatched.
@(private = "file")
press_end :: proc(at: win.POINT, kind: Pointer) -> bool {
	h, wnd, taken, touch := g_press.h, g_press.wnd, g_press.taken, g_press.touch
	g_press = {}
	p, _ := scroll_client(wnd, at)
	scroll_press(h, kind, dp(p.x), dp(p.y))
	if !taken do return false
	if !touch && win.GetCapture() == wnd do win.ReleaseCapture()
	return true
}

// The Scroll `w` is in, or is, and its state; nil past the top-level window.
@(private = "file")
scroll_around :: proc(w: win.HWND) -> (win.HWND, ^Scroll_State) {
	for w := w; w != nil; w = win.GetParent(w) {
		if class_is(w, CLASS_SCROLL) {
			if h := (^Scroll_State)(uintptr(win.GetWindowLongPtrW(w, win.GWLP_USERDATA))); h != nil do return w, h
		}
		if win.GetWindowLongPtrW(w, win.GWL_STYLE) & win.LONG_PTR(win.WS_CHILD) == 0 do break
	}
	return nil, nil
}

// The innermost Scroll around `w` with hdrag whose viewport holds `at` (screen px).
@(private = "file")
scroll_hdrag_at :: proc(w: win.HWND, at: win.POINT) -> (win.HWND, ^Scroll_State) {
	for s, h := scroll_around(w); h != nil; s, h = scroll_around(win.GetParent(s)) {
		if _, inside := scroll_client(s, at); inside && h.scroll.hdrag != nil do return s, h
	}
	return nil, nil
}

// A screen point in the Scroll's viewport (its client area, px), and whether it is inside.
@(private = "file")
scroll_client :: proc "contextless" (wnd: win.HWND, at: win.POINT) -> (win.POINT, bool) {
	p := at
	win.ScreenToClient(wnd, &p)
	size := window_size(wnd)
	return p, p.x >= 0 && p.y >= 0 && p.x < size.x && p.y < size.y
}
