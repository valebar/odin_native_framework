#+build windows
#+private
package nv

// Windows label backend: a Static in the title font for a heading, else the message font (label_new
// in flex_windows.odin, shared with the navigation bar's title), changed by the style. The handle
// sits in the Static's GWLP_USERDATA for ctlcolor_static, which gives it its color. SS_LEFT /
// SS_CENTER / SS_RIGHT place the lines (they word-wrap: a `wrap` label breaks at its width); a
// single line adds SS_ENDELLIPSIS, which draws one line only; a left-aligned text with a "\n" is
// SS_LEFTNOWORDWRAP, clipped at the edge.

import "core:math"
import "core:strings"
import win "core:sys/windows"

@(private)
_label_init :: proc(h: ^Label_State) {
	font := style_font(h.label.style, h.label.heading ? g_windows.title : g_windows.font)
	label := label_new(h.label.text, g_windows.parking, win.WS_VISIBLE, font)
	windows_label_lines(label, h)
	win.SetWindowLongPtrW(label, win.GWLP_USERDATA, win.LONG_PTR(uintptr(h)))
	h.root = View(label)
}

// The core measures the new text.
@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text not_in parts do return
	label := win.HWND(h.root)
	windows_label_lines(label, h) // before the text's repaint
	win.SetWindowTextW(label, wstr(h.label.text))
}

// The height of the lines as the Static breaks them (DT_WORDBREAK) at `width`, floored to whole
// px: the frame px_rect gives is never narrower.
@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	label := win.HWND(h.root)
	dc := win.GetDC(label)
	defer win.ReleaseDC(label, dc)
	old := win.SelectObject(dc, win.HGDIOBJ(control_font(label)))
	defer win.SelectObject(dc, old)
	rc := win.RECT{right = i32(math.floor(width * f64(g_windows.dpi) / 96 + 1e-6))}
	flags := win.DrawTextFormat(u32(DT_LINES_CALC) | u32(win.DrawTextFormat.DT_WORDBREAK))
	win.DrawTextW(dc, wstr(h.label.text), -1, &rc, flags)
	return dp(rc.bottom)
}

// The alignment, and one line with an ellipsis, or several lines (broken or clipped at the edge).
@(private)
windows_label_lines :: proc(label: win.HWND, h: ^Label_State) {
	style := win.GetWindowLongPtrW(label, win.GWL_STYLE) &~ win.LONG_PTR(win.SS_TYPEMASK | win.SS_ENDELLIPSIS)
	aligns := [Text_Align]u32{.Start = win.SS_LEFT, .Center = win.SS_CENTER, .End = win.SS_RIGHT}
	lines := h.label.wrap || strings.contains(h.label.text, "\n")
	switch {
	case !lines:
		style |= win.LONG_PTR(aligns[h.label.align] | win.SS_ENDELLIPSIS)
	case h.label.wrap || h.label.align != .Start: // a "\n" text centred or at the end breaks when too narrow
		style |= win.LONG_PTR(aligns[h.label.align])
	case:
		style |= win.LONG_PTR(win.SS_LEFTNOWORDWRAP)
	}
	win.SetWindowLongPtrW(label, win.GWL_STYLE, style)
}
