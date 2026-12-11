#+build windows
#+private
package nv

// Windows Row / Column backend: an "NVFlex" window holding the children, which the core places.

import "core:strings"
import win "core:sys/windows"

@(private)
_flex_create :: proc(f: Flex) -> View {
	box := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_FLEX), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, nil)
	// SetParent puts a child on top, and the z-order is the Tab order: the last one goes first.
	#reverse for c in f.children do win.SetParent(win.HWND(c.view), box)
	return View(box)
}

// A single-line Static in `font` (label_windows.odin and the navigation bar's title); `style` adds
// to the label styles (the navigation bar centers its title vertically with SS_CENTERIMAGE).
@(private)
label_new :: proc(text: string, parent: win.HWND, style: win.DWORD, font: win.HFONT) -> win.HWND {
	label := win.CreateWindowExW(0, wstr("Static"), wstr(text),
		win.WS_CHILD | win.SS_LEFT | win.SS_NOPREFIX | win.SS_ENDELLIPSIS | style,
		0, 0, 0, 0, parent, nil, g_windows.hinstance, nil)
	win.SendMessageW(label, win.WM_SETFONT, win.WPARAM(uintptr(font)), 0)
	return label
}

// A multi-line Static's extent, as SS_LEFTNOWORDWRAP draws it.
@(private) DT_LINES_CALC :: win.DrawTextFormat(u32(win.DrawTextFormat.DT_CALCRECT) | u32(win.DrawTextFormat.DT_NOPREFIX) | u32(win.DrawTextFormat.DT_EXPANDTABS))

// A leaf's natural size in px (_view_measure): text extent for labels, one line for inputs, the
// title for buttons, the FAB and the tab bar's own; 0 for anything else.
@(private)
measure :: proc(hwnd: win.HWND) -> [2]i32 {
	switch class_name(hwnd) {
	case CLASS_INPUT:
		return input_measure(hwnd)
	case CLASS_BUTTON:
		return button_measure(hwnd)
	case CLASS_FAB:
		return fab_measure(hwnd)
	case CLASS_TABBAR:
		return tabbar_measure(hwnd)
	case CLASS_TOGGLE, CLASS_SELECT, CLASS_SLIDER, CLASS_SEGMENTED:
		return control_measure(hwnd)
	case "Static":
		if h := (^Label_State)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA))); h != nil && label_spaced(h) do return spaced_label_measure(hwnd, h)
		buf: [256]u16
		n := win.GetWindowTextW(hwnd, &buf[0], len(buf))
		text, _ := win.utf16_to_utf8(buf[:n], context.temp_allocator)
		dc := win.GetDC(hwnd)
		defer win.ReleaseDC(hwnd, dc)
		font := win.HFONT(uintptr(win.SendMessageW(hwnd, win.WM_GETFONT, 0, 0)))
		if strings.contains(text, "\n") { // a multi-line label (label_windows.odin)
			old := win.SelectObject(dc, win.HGDIOBJ(font))
			defer win.SelectObject(dc, old)
			rc: win.RECT
			win.DrawTextW(dc, wstr(text), -1, &rc, DT_LINES_CALC)
			return {rc.right, rc.bottom}
		}
		sz := gdi_text_size(dc, font, text)
		return {sz.cx, sz.cy}
	}
	return {}
}
