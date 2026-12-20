#+build windows
#+private
package nv

import win "core:sys/windows"

// Windows View_List holders: a Flex window (child windows clip to it) whose rows the core places;
// a row taken out (or a Scroll's old child) is hidden at once and destroyed through WM_NV_DESTROY:
// this may run inside one of its messages.

_holder_create :: proc() -> View {
	return _flex_create({})
}

_holder_add :: proc(holder, child: View) {
	win.SetParent(win.HWND(child), win.HWND(holder))
}

_holder_remove :: proc(holder, child: View, scope: ^Scope) {
	o := win.HWND(child)
	windows_unfocus_within(o)
	win.ShowWindow(o, win.SW_HIDE)
	win.PostMessageW(g_windows.root, WM_NV_DESTROY, win.WPARAM(uintptr(scope)), win.LPARAM(uintptr(o)))
}
