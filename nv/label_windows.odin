#+build windows
#+private
package nv

// Windows label backend: a Static in the title font for a heading, else the message font (label_new
// in flex_windows.odin, shared with the navigation bar's title), changed by the style. The handle
// sits in the Static's GWLP_USERDATA for ctlcolor_static, which gives it its color. SS_LEFT /
// SS_CENTER / SS_RIGHT place the lines (they word-wrap: a `wrap` label breaks at its width); a
// single line adds SS_ENDELLIPSIS, which draws one line only; a left-aligned text with a "\n" is
// SS_LEFTNOWORDWRAP, clipped at the edge. A Static does neither letter spacing nor a line height:
// a label with either paints its own lines (spaced_label_proc).

import "core:math"
import "core:strings"
import win "core:sys/windows"

@(private)
_label_init :: proc(h: ^Label_State) {
	font := style_font(h.label.style, h.label.heading ? g_windows.title : g_windows.font)
	label := label_new(h.label.text, g_windows.parking, win.WS_VISIBLE, font)
	windows_label_lines(label, h)
	win.SetWindowLongPtrW(label, win.GWLP_USERDATA, win.LONG_PTR(uintptr(h)))
	if label_spaced(h) do win.SetWindowSubclass(label, spaced_label_proc, 0, win.DWORD_PTR(uintptr(h)))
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
	if label_spaced(h) {
		px_width := i32(math.floor(width * f64(g_windows.dpi) / 96 + 1e-6))
		sl := spaced_label_begin(dc, label, h)
		defer spaced_label_end(sl)
		return dp(spaced_label_height(sl, len(spaced_label_lines(&sl, h, px_width))))
	}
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

label_spaced :: proc "contextless" (h: ^Label_State) -> bool {
	return h.label.style.letter_spacing != 0 || h.label.style.line_height > 0
}

// A spaced label's font in a DC, its spacing in px, and its line box: `box` px high, the text's
// top `top` px into it. GDI's own character extra is whole px, and DrawText ignores it when it
// breaks or ellipsizes, so each character's advance is set (ExtTextOutW) from the plain extents.
Spaced_Label :: struct {
	dc:       win.HDC,
	old_font: win.HGDIOBJ,
	spacing:  f64,
	box, top: f64,
}

spaced_label_begin :: proc(dc: win.HDC, label: win.HWND, h: ^Label_State) -> (sl: Spaced_Label) {
	sl.dc = dc
	sl.old_font = win.SelectObject(dc, win.HGDIOBJ(control_font(label)))
	sl.spacing = h.label.style.letter_spacing * f64(g_windows.dpi) / 96
	tm: win.TEXTMETRICW
	win.GetTextMetricsW(dc, &tm)
	s := h.label.style
	s.size = f64(tm.tmHeight - tm.tmInternalLeading) // the em, px
	baseline: f64
	baseline, sl.box = text_line_box(f64(tm.tmAscent), f64(tm.tmDescent), s)
	sl.top = baseline - f64(tm.tmAscent)
	return
}

spaced_label_end :: proc(sl: Spaced_Label) {
	win.SelectObject(sl.dc, sl.old_font)
}

// Whole px, rounded up.
spaced_label_height :: proc(sl: Spaced_Label, lines: int) -> i32 {
	return i32(math.ceil(f64(lines) * sl.box - 1e-6))
}

// Where each UTF-16 unit of `w` ends, px from the line's start, with the spacing after every
// character (a surrogate pair is one).
spaced_ends :: proc(sl: Spaced_Label, w: []u16) -> []f64 {
	ends := make([]f64, len(w), context.temp_allocator)
	if len(w) == 0 do return ends
	dx := make([]i32, len(w), context.temp_allocator)
	size: win.SIZE
	GetTextExtentExPointW(sl.dc, win.LPCWSTR(raw_data(w)), i32(len(w)), 0, nil, raw_data(dx), &size)
	extra: f64
	for u, i in w {
		if u < 0xD800 || u >= 0xDC00 do extra += sl.spacing
		ends[i] = f64(dx[i]) + extra
	}
	return ends
}

// The lines, broken at `width` px when the label wraps, else at each "\n".
spaced_label_lines :: proc(sl: ^Spaced_Label, h: ^Label_State, width: i32) -> []string {
	if h.label.wrap do return text_break_lines(h.label.text, f64(width), sl, spaced_fit)
	return strings.split_lines(h.label.text, context.temp_allocator)
}

// The bytes of `s` that fit in `width` px.
@(private = "file")
spaced_fit :: proc(user: rawptr, s: string, width: f64) -> int {
	ends := spaced_ends((^Spaced_Label)(user)^, win.utf8_to_utf16(s, context.temp_allocator))
	fit := 0
	for fit < len(ends) && ends[fit] <= width + 1e-6 do fit += 1
	units := 0
	for r, i in s { // UTF-16 units back to bytes
		if units >= fit do return i
		units += r >= 0x10000 ? 2 : 1
	}
	return len(s)
}

// The natural size in px: the widest line by the line boxes.
spaced_label_measure :: proc(label: win.HWND, h: ^Label_State) -> [2]i32 {
	dc := win.GetDC(label)
	defer win.ReleaseDC(label, dc)
	sl := spaced_label_begin(dc, label, h)
	defer spaced_label_end(sl)
	lines := strings.split_lines(h.label.text, context.temp_allocator)
	width: f64
	for line in lines {
		if ends := spaced_ends(sl, win.utf8_to_utf16(line, context.temp_allocator)); len(ends) > 0 do width = max(width, ends[len(ends) - 1])
	}
	return {i32(math.ceil(width - 1e-6)), spaced_label_height(sl, len(lines))}
}

// One line at `x`, `y` px, each character at its spaced position rounded to whole px.
@(private = "file")
spaced_draw :: proc(sl: Spaced_Label, w: []u16, ends: []f64, x, y: f64, clip: ^win.RECT) {
	if len(w) == 0 do return
	dx := make([]i32, len(w), context.temp_allocator)
	x0 := i32(math.round(x))
	prev := x0
	for e, i in ends {
		next := i32(math.round(x + e))
		dx[i] = next - prev
		prev = next
	}
	ExtTextOutW(sl.dc, x0, i32(math.round(y)), ETO_CLIPPED, clip, win.LPCWSTR(raw_data(w)), u32(len(w)), raw_data(dx))
}

// Paints each line in its box on WM_CTLCOLORSTATIC's colour and brush, as the Static would; one
// line that does not wrap ends in an ellipsis when it is too wide.
spaced_label_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM, id: win.UINT_PTR, ref: win.DWORD_PTR) -> win.LRESULT {
	switch msg {
	case win.WM_PAINT:
		h := (^Label_State)(uintptr(ref))
		context = g_windows.ctx
		callback_enter()
		defer callback_exit()
		ps: win.PAINTSTRUCT
		dc := win.BeginPaint(hwnd, &ps)
		defer win.EndPaint(hwnd, &ps)
		rc: win.RECT
		win.GetClientRect(hwnd, &rc)
		brush := win.HBRUSH(uintptr(win.SendMessageW(win.GetParent(hwnd), win.WM_CTLCOLORSTATIC, win.WPARAM(uintptr(dc)), win.LPARAM(uintptr(hwnd)))))
		if brush != nil do win.FillRect(dc, &rc, brush)
		sl := spaced_label_begin(dc, hwnd, h)
		defer spaced_label_end(sl)
		lines := spaced_label_lines(&sl, h, rc.right)
		width := f64(rc.right)
		for line, i in lines {
			w := win.utf8_to_utf16(line, context.temp_allocator)
			ends := spaced_ends(sl, w)
			lw := len(ends) > 0 ? ends[len(ends) - 1] : 0
			if lw > width + 1e-6 && len(lines) == 1 && !h.label.wrap {
				ell := spaced_ends(sl, {0x2026})[0]
				k := 0
				for k < len(ends) && ends[k] + ell <= width + 1e-6 do k += 1
				if k > 0 && w[k - 1] >= 0xD800 && w[k - 1] < 0xDC00 do k -= 1 // not half a pair
				cut := make([]u16, k + 1, context.temp_allocator)
				copy(cut, w[:k])
				cut[k] = 0x2026
				w, ends = cut, spaced_ends(sl, cut)
				lw = ends[len(ends) - 1]
			}
			x: f64
			switch h.label.align {
			case .Start:
			case .Center: x = (width - lw) / 2
			case .End:    x = width - lw
			}
			spaced_draw(sl, w, ends, x, f64(i) * sl.box + sl.top, &rc)
		}
		return 0
	case win.WM_SETTEXT: // a Static paints new text at once, outside WM_PAINT: hide that paint
		if !win.IsWindowVisible(hwnd) do break
		win.SendMessageW(hwnd, win.WM_SETREDRAW, 0, 0)
		r := win.DefSubclassProc(hwnd, msg, wparam, lparam)
		win.SendMessageW(hwnd, win.WM_SETREDRAW, 1, 0)
		win.InvalidateRect(hwnd, nil, true)
		return r
	case win.WM_SIZE: // a Static repaints only what a resize exposed
		win.InvalidateRect(hwnd, nil, true)
	case win.WM_NCDESTROY:
		RemoveWindowSubclass(hwnd, spaced_label_proc, id)
	}
	return win.DefSubclassProc(hwnd, msg, wparam, lparam)
}
