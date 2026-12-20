#+build windows
#+private
package nv

// Windows (Win32) app backend. The main window is created hidden before the root page is built,
// so the controls `build` creates have a parent (see win32.odin), then shown once the tree
// exists. An NVNav host (nav_windows.odin) fills the client area and holds the pages; the app
// quits when the window closes.

import win "core:sys/windows"

@(private)
_run :: proc() {
	g_windows.ctx = context
	defer quit_notify() // the message loop ended: the window is gone
	g_windows.hinstance = win.HINSTANCE(win.GetModuleHandleW(nil))
	win.SetProcessDpiAwarenessContext(win.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) // also in the manifest
	icc := win.INITCOMMONCONTROLSEX{size_of(win.INITCOMMONCONTROLSEX), win.ICC_LISTVIEW_CLASSES | win.ICC_STANDARD_CLASSES}
	win.InitCommonControlsEx(&icc)
	theme_start()
	theme_windows_brushes()
	register_classes()
	gdiplus_init()
	timers_start()

	style := win.WS_OVERLAPPEDWINDOW | win.WS_CLIPCHILDREN
	wnd := win.CreateWindowExW(0, wstr(CLASS_WINDOW), wstr(g_window_title != "" ? g_window_title : g_nav[0].page.title), style,
		win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT, win.CW_USEDEFAULT,
		nil, nil, g_windows.hinstance, nil)
	g_windows.parking = wnd
	g_windows.dpi = win.GetDpiForWindow(wnd)
	create_fonts()
	theme_window_frame(wnd)

	// The client area asked for (window_set_size, 400×600 by default) at the window's DPI, within
	// the work area.
	w, h := window_initial_size()
	rc := win.RECT{0, 0, px(w), px(h)}
	win.AdjustWindowRectExForDpi(&rc, style, false, 0, g_windows.dpi)
	width, height := rc.right - rc.left, rc.bottom - rc.top
	work: win.RECT
	if win.SystemParametersInfoW(win.SPI_GETWORKAREA, 0, &work, 0) {
		width, height = min(width, work.right - work.left), min(height, work.bottom - work.top)
	}
	win.SetWindowPos(wnd, nil, 0, 0, width, height, win.SWP_NOMOVE | win.SWP_NOZORDER | win.SWP_NOACTIVATE)

	nav_create_host(wnd)
	callback_enter()
	nav_show_root()
	callback_exit()
	layout_root(wnd)
	win.ShowWindow(wnd, win.SW_SHOW)

	// With a short timer queued the loop also waits on its high-resolution timer (scaffold_windows.odin).
	msg: win.MSG
	for {
		if hires_waiting() {
			if MsgWaitForMultipleObjectsEx(1, &g_timers.hires, win.INFINITE, win.QS_ALLINPUT, MWMO_INPUTAVAILABLE) == win.WAIT_OBJECT_0 {
				hires_fire()
				continue
			}
			for win.PeekMessageW(&msg, nil, 0, 0, win.PM_REMOVE) {
				if msg.message == win.WM_QUIT do return
				dispatch_message(&msg)
			}
			continue
		}
		if win.GetMessageW(&msg, nil, 0, 0) <= 0 do return
		dispatch_message(&msg)
	}
}

// The dialog manager first: Tab / Shift+Tab move the focus through the WS_TABSTOP controls (into
// the WS_EX_CONTROLPARENT holders), arrows through a group, and Enter clicks the focused button
// (window_proc). A control that wants a key says so in WM_GETDLGCODE (an input's Return, a canvas
// with on_key). Characters skip it: it would read an '&' in a title as a mnemonic and click on a key.
@(private)
dispatch_message :: proc(msg: ^win.MSG) {
	if scroll_pull_filter(msg) || scroll_press_filter(msg) do return
	is_char := msg.message == win.WM_CHAR || msg.message == win.WM_SYSCHAR
	if !is_char && win.IsDialogMessageW(g_windows.parking, msg) do return
	win.TranslateMessage(msg)
	win.DispatchMessageW(msg)
}

@(private)
layout_root :: proc "contextless" (wnd: win.HWND) {
	if g_windows.root == nil do return
	rc: win.RECT
	win.GetClientRect(wnd, &rc)
	win.MoveWindow(g_windows.root, 0, 0, rc.right, rc.bottom, true)
}

@(private)
window_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	context = g_windows.ctx
	switch msg {
	case win.WM_SIZE:
		layout_root(hwnd)
		if hwnd == g_windows.parking && wparam != win.SIZE_MINIMIZED {
			scale := f64(g_windows.dpi) / 96
			window_size_notify(f64(win.LOWORD(lparam)) / scale, f64(win.HIWORD(lparam)) / scale)
		}
		return 0
	case win.WM_CTLCOLORSTATIC:
		return ctlcolor_static(wparam, lparam)
	case win.WM_CTLCOLORBTN:
		return ctlcolor_button(lparam)
	case win.WM_ERASEBKGND:
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_TIMER: // a scaffold timer, by its id (scaffold_windows.odin)
		win.KillTimer(hwnd, win.UINT_PTR(wparam))
		timer_fire_id(uintptr(wparam))
		return 0
	case WM_NV_POSTED: // post_main from any thread (scaffold_windows.odin)
		timer_fire((^Timer)(rawptr(uintptr(lparam))))
		return 0
	case WM_NV_FETCHED: // posted by a download's worker thread (image_windows.odin)
		f := (^Fetch)(uintptr(lparam))
		context = f.ctx
		fetch_notify(f)
		return 0
	case win.WM_SETTINGCHANGE: // the OS light / dark setting, among others
		if lparam == 0 do return 0
		callback_enter()
		defer callback_exit()
		area, _ := win.utf16_to_utf8(string16_of(win.wstring(rawptr(uintptr(lparam)))), context.temp_allocator)
		if area == "ImmersiveColorSet" do theme_notify()
		return 0
	case win.WM_DPICHANGED:
		// Fonts and row heights keep the DPI they were created with; only the window follows.
		r := (^win.RECT)(uintptr(lparam))
		win.SetWindowPos(hwnd, nil, r.left, r.top, r.right - r.left, r.bottom - r.top, win.SWP_NOZORDER | win.SWP_NOACTIVATE)
		return 0
	case win.WM_ACTIVATE:
		// DefWindowProc focuses the window itself: keep the focused child across a deactivation.
		if hwnd != g_windows.parking do break
		if win.LOWORD(wparam) == 0 { // WA_INACTIVE
			f := win.GetFocus()
			g_windows.focus = f != nil && win.IsChild(hwnd, f) ? f : nil
		} else if win.HIWORD(wparam) == 0 { // not minimized: the saved focus is given back or dropped
			f := g_windows.focus
			g_windows.focus = nil
			if f != nil && win.IsWindow(f) && win.IsChild(hwnd, f) && win.IsWindowVisible(f) {
				win.SetFocus(f)
				return 0
			}
		}
	case win.WM_DESTROY:
		win.PostQuitMessage(0)
		return 0
	case win.WM_COMMAND:
		// The dialog manager's Enter on a push button arrives here, not at the button's parent
		// (BN_CLICKED with the button): hand it on, as the button's own click would go.
		b := win.HWND(uintptr(lparam))
		if hwnd != g_windows.parking || b == nil || win.HIWORD(u32(wparam)) != win.BN_CLICKED || !win.IsChild(hwnd, b) do break
		if p := win.GetParent(b); p != hwnd do return win.SendMessageW(p, msg, wparam, lparam)
	case win.WM_COPYDATA: // a path send_open_file handed over (open_files_windows.odin)
		if open_files_copydata(hwnd, (^win.COPYDATASTRUCT)(uintptr(lparam))) do return 1
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

@(private)
_immersive_changed :: proc() {}

// The window closes as at its close button; the loop ends, then the quit handler runs.
@(private)
_quit :: proc() {
	win.PostMessageW(g_windows.parking, win.WM_CLOSE, 0, 0)
}

@(private)
_set_window_title :: proc(title: string) {
	if g_windows.parking == nil do return
	// An empty title gives the caption back to the top page's title.
	win.SetWindowTextW(g_windows.parking, wstr(title != "" ? title : g_nav[len(g_nav) - 1].page.title))
}
