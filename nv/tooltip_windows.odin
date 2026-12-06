#+build windows
#+private
package nv

// Win32 tooltips: one TOOLTIPS_CLASS control for the app. A canvas has one tool (uId 1) whose
// rect and text are the hovered area's (canvas_tooltip from canvas_hover_notify, which WM_MOUSEMOVE
// and WM_MOUSELEAVE feed), the mouse messages relayed to it after the update; a view's own and the
// bar's icon actions are subclassing tools (TTF_IDISHWND, the view and its children). No bubble:
// a touch press is a mouse press here.

import win "core:sys/windows"

g_win_tip: win.HWND

win_tip :: proc() -> win.HWND {
	if g_win_tip != nil do return g_win_tip
	icc := win.INITCOMMONCONTROLSEX{size_of(win.INITCOMMONCONTROLSEX), win.ICC_BAR_CLASSES}
	win.InitCommonControlsEx(&icc)
	g_win_tip = win.CreateWindowExW(win.WS_EX_TOPMOST, wstr(win.TOOLTIPS_CLASS), nil, win.WS_POPUP | win.TTS_ALWAYSTIP | win.TTS_NOPREFIX,
		win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT, g_windows.parking, nil, g_windows.hinstance, nil)
	win.SendMessageW(g_win_tip, win.TTM_SETMAXTIPWIDTH, 0, win.LPARAM(px(400))) // wraps long texts
	return g_win_tip
}

_canvas_tooltip :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {
	tip := win_tip()
	ti := win.TOOLINFOW{cbSize = size_of(win.TOOLINFOW), hwnd = win.HWND(h.view), uId = 1}
	win.SendMessageW(tip, win.TTM_DELTOOLW, 0, win.LPARAM(uintptr(&ti)))
	if text == "" do return
	ti.rect = {px(rect[0]), px(rect[1]), px(rect[0] + rect[2]), px(rect[1] + rect[3])}
	ti.lpszText = win.LPWSTR(rawptr(wstr(text)))
	win.SendMessageW(tip, win.TTM_ADDTOOLW, 0, win.LPARAM(uintptr(&ti)))
}

// A canvas's mouse message, for its tool's delay and hiding.
win_tip_relay :: proc(hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) {
	if g_win_tip == nil do return
	m := win.MSG{hwnd = hwnd, message = msg, wParam = wparam, lParam = lparam}
	win.SendMessageW(g_win_tip, win.TTM_RELAYEVENT, 0, win.LPARAM(uintptr(&m)))
}

// From the canvas's disposer: its tool goes with it.
win_tip_canvas_gone :: proc(hwnd: win.HWND) {
	if g_win_tip == nil do return
	ti := win.TOOLINFOW{cbSize = size_of(win.TOOLINFOW), hwnd = hwnd, uId = 1}
	win.SendMessageW(g_win_tip, win.TTM_DELTOOLW, 0, win.LPARAM(uintptr(&ti)))
}

// A subclassing tool for the window, replacing one it had; "" only removes it.
win_tip_set :: proc(hwnd: win.HWND, text: string) {
	tip := win_tip()
	ti := win.TOOLINFOW{cbSize = size_of(win.TOOLINFOW), uFlags = win.TTF_IDISHWND | win.TTF_SUBCLASS, hwnd = hwnd, uId = win.UINT_PTR(uintptr(hwnd))}
	win.SendMessageW(tip, win.TTM_DELTOOLW, 0, win.LPARAM(uintptr(&ti)))
	if text == "" do return
	ti.lpszText = win.LPWSTR(rawptr(wstr(text)))
	win.SendMessageW(tip, win.TTM_ADDTOOLW, 0, win.LPARAM(uintptr(&ti)))
}

Win_Tip_Views :: struct {
	hwnds: []win.HWND,
}

_view_set_tooltip :: proc(v: View, text: string) {
	hwnd := win.HWND(v)
	n := 1
	for c := win.GetWindow(hwnd, win.GW_CHILD); c != nil; c = win.GetWindow(c, win.GW_HWNDNEXT) do n += 1
	t := scope_new_in(Win_Tip_Views)
	t.hwnds = make([]win.HWND, n, scope_allocator(scope_current()))
	t.hwnds[0] = hwnd
	i := 1
	for c := win.GetWindow(hwnd, win.GW_CHILD); c != nil && i < n; c = win.GetWindow(c, win.GW_HWNDNEXT) {
		t.hwnds[i] = c
		i += 1
	}
	for w in t.hwnds do win_tip_set(w, text)
	scope_on_dispose(win_tip_views_dispose, t)
}

win_tip_views_dispose :: proc(data: rawptr) {
	for w in (^Win_Tip_Views)(data).hwnds do win_tip_set(w, "")
}

_tip_bubble_show :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {}
_tip_bubble_hide :: proc() {}
