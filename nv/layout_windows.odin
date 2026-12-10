#+build windows
#+private
package nv

// Windows Layout backend: an "NVLayout" window holding the child; the core's layout calls on_layout.

import win "core:sys/windows"

@(private)
_layout_init :: proc(h: ^Layout_State) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_LAYOUT), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, nil)
	win.SetParent(win.HWND(h.layout.child), wnd)
	h.root = View(wnd)
}
