#+build windows
#+private
package nv

// Windows label backend: a Static in the title font for a heading, else the message font (label_new
// in flex_windows.odin, shared with the navigation bar's title), changed by the style. The handle
// sits in the Static's GWLP_USERDATA for ctlcolor_static, which gives it its color. SS_LEFT /
// SS_CENTER / SS_RIGHT place the lines (they word-wrap: a `wrap` label breaks at its width); a
// single line adds SS_ENDELLIPSIS, which draws one line only; a left-aligned text with a "\n" is
// SS_LEFTNOWORDWRAP, clipped at the edge. A Static does neither letter spacing, a line height,
// spans in styles of their own nor max_lines: a label with any paints its own lines
// (spaced_label_proc), its window text the whole (the spans', then `text`).

import "core:math"
import "core:strings"
import win "core:sys/windows"

@(private)
_label_init :: proc(h: ^Label_State) {
	font := style_font(h.label.style, h.label.heading ? g_windows.title : g_windows.font)
	label := label_new(label_window_text(h), g_windows.parking, win.WS_VISIBLE, font)
	windows_label_lines(label, h)
	win.SetWindowLongPtrW(label, win.GWLP_USERDATA, win.LONG_PTR(uintptr(h)))
	if label_drawn(h) do win.SetWindowSubclass(label, spaced_label_proc, 0, win.DWORD_PTR(uintptr(h)))
	h.root = View(label)
}

// The core measures the new text.
@(private)
_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	if .Text not_in parts do return
	label := win.HWND(h.root)
	windows_label_lines(label, h) // before the text's repaint
	win.SetWindowTextW(label, wstr(label_window_text(h)))
}

// The Static's text: the spans', then `text`.
@(private = "file")
label_window_text :: proc(h: ^Label_State) -> string {
	return len(h.label.spans) > 0 ? label_full_text(h, context.temp_allocator) : h.label.text
}

// The height of the lines as the Static breaks them (DT_WORDBREAK) at `width`, floored to whole
// px: the frame px_rect gives is never narrower.
@(private)
_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	label := win.HWND(h.root)
	dc := win.GetDC(label)
	defer win.ReleaseDC(label, dc)
	if label_drawn(h) {
		px_width := i32(math.floor(width * f64(g_windows.dpi) / 96 + 1e-6))
		sl := spaced_label_begin(dc, label, h)
		defer spaced_label_end(sl)
		lines, _ := spaced_label_lines(&sl, h, px_width)
		return dp(spaced_label_height(sl, len(lines)))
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

// The labels spaced_label_proc paints.
label_drawn :: proc "contextless" (h: ^Label_State) -> bool {
	s := h.label.style
	return s.letter_spacing != 0 || s.line_height > 0 || len(h.label.spans) > 0 || (h.label.wrap && h.label.max_lines > 0)
}

// `lines` cut to max_lines (wrap only); `cut` when there were more.
@(private = "file")
spaced_clamp :: proc(h: ^Label_State, lines: []string) -> ([]string, bool) {
	if h.label.wrap && h.label.max_lines > 0 && len(lines) > h.label.max_lines do return lines[:h.label.max_lines], true
	return lines, false
}

// A drawn label's runs (the spans', then the text's, in `full`) with their fonts in a DC, and one
// line box for all: `box` px high, the tallest run's (a span's may make every line taller). GDI's
// own character extra is whole px, and DrawText ignores it when it breaks or ellipsizes, so each
// character's advance is set (ExtTextOutW) from the plain extents.
Spaced_Label :: struct {
	dc:       win.HDC,
	old_font: win.HGDIOBJ,
	full:     string,
	runs:     []Spaced_Run,
	box:      f64,
}

// A run's bytes of `full`, its font, colour (alpha 0: WM_CTLCOLORSTATIC's), spacing in px and
// where its text's top is in the line box.
Spaced_Run :: struct {
	start, end: int,
	font:       win.HFONT,
	color:      Color,
	spacing:    f64,
	top:        f64,
}

// A line's piece in one run, in UTF-16.
Spaced_Seg :: struct {
	run: int,
	w:   []u16,
}

spaced_label_begin :: proc(dc: win.HDC, label: win.HWND, h: ^Label_State) -> (sl: Spaced_Label) {
	sl.dc = dc
	sl.full = label_full_text(h, context.temp_allocator)
	n := len(h.label.spans)
	sl.runs = make([]Spaced_Run, n + 1, context.temp_allocator)
	ascents := make([]f64, n + 1, context.temp_allocator)
	baselines := make([]f64, n + 1, context.temp_allocator)
	boxes := make([]f64, n + 1, context.temp_allocator)
	sl.old_font = win.SelectObject(dc, win.HGDIOBJ(control_font(label)))
	base := h.label.heading ? g_windows.title : g_windows.font
	at := 0
	for &r, i in sl.runs {
		s, text, font := h.label.style, h.label.text, control_font(label)
		if i < n do s, text, font = h.label.spans[i].style, h.label.spans[i].text, style_font(h.label.spans[i].style, base)
		r.start, r.end, r.font, r.color = at, at + len(text), font, s.color
		at = r.end
		r.spacing = s.letter_spacing * f64(g_windows.dpi) / 96
		win.SelectObject(dc, win.HGDIOBJ(font))
		tm: win.TEXTMETRICW
		win.GetTextMetricsW(dc, &tm)
		s.size = f64(tm.tmHeight - tm.tmInternalLeading) // the em, px
		ascents[i] = f64(tm.tmAscent)
		baselines[i], boxes[i] = text_line_box(f64(tm.tmAscent), f64(tm.tmDescent), s)
	}
	// The text's box, as tall below and above the baseline as the spans' need.
	sl.box = boxes[n]
	baseline := baselines[n]
	for i in 0 ..< n {
		below := max(sl.box - baseline, boxes[i] - baselines[i])
		baseline = max(baseline, baselines[i])
		sl.box = baseline + below
	}
	for &r, i in sl.runs do r.top = baseline - ascents[i]
	return
}

spaced_label_end :: proc(sl: Spaced_Label) {
	win.SelectObject(sl.dc, sl.old_font)
}

// Whole px, rounded up.
spaced_label_height :: proc(sl: Spaced_Label, lines: int) -> i32 {
	return i32(math.ceil(f64(lines) * sl.box - 1e-6))
}

// The line `s` (a slice of sl.full) in its runs' pieces.
spaced_segs :: proc(sl: ^Spaced_Label, s: string) -> []Spaced_Seg {
	segs := make([dynamic]Spaced_Seg, context.temp_allocator)
	if len(s) == 0 do return segs[:]
	a := int(uintptr(raw_data(s)) - uintptr(raw_data(sl.full)))
	for r, i in sl.runs {
		lo, hi := max(a, r.start), min(a + len(s), r.end)
		if lo < hi do append(&segs, Spaced_Seg{i, win.utf8_to_utf16(sl.full[lo:hi], context.temp_allocator)})
	}
	return segs[:]
}

// Where each UTF-16 unit of `segs` ends, px from the line's start, with its run's spacing after
// every character (a surrogate pair is one).
spaced_ends :: proc(sl: ^Spaced_Label, segs: []Spaced_Seg) -> []f64 {
	n := 0
	for sg in segs do n += len(sg.w)
	ends := make([]f64, n, context.temp_allocator)
	at, x := 0, 0.0
	for sg in segs {
		if len(sg.w) == 0 do continue
		r := sl.runs[sg.run]
		win.SelectObject(sl.dc, win.HGDIOBJ(r.font))
		dx := make([]i32, len(sg.w), context.temp_allocator)
		size: win.SIZE
		GetTextExtentExPointW(sl.dc, win.LPCWSTR(raw_data(sg.w)), i32(len(sg.w)), 0, nil, raw_data(dx), &size)
		extra: f64
		for u, i in sg.w {
			if u < 0xD800 || u >= 0xDC00 do extra += r.spacing
			ends[at + i] = x + f64(dx[i]) + extra
		}
		at += len(sg.w)
		x = ends[at - 1]
	}
	return ends
}

// UTF-16 unit `i` of `segs`.
@(private = "file")
spaced_unit :: proc(segs: []Spaced_Seg, i: int) -> u16 {
	i := i
	for sg in segs {
		if i < len(sg.w) do return sg.w[i]
		i -= len(sg.w)
	}
	return 0
}

// The first `k` units of `segs`, then an ellipsis in the text's run (CSS draws it in the block's
// style), with the unit before it when that is the text's too.
@(private = "file")
spaced_cut :: proc(sl: ^Spaced_Label, segs: []Spaced_Seg, k: int) -> []Spaced_Seg {
	out := make([dynamic]Spaced_Seg, context.temp_allocator)
	k := k
	for sg in segs {
		if k <= 0 do break
		n := min(k, len(sg.w))
		append(&out, Spaced_Seg{sg.run, sg.w[:n]})
		k -= n
	}
	text := len(sl.runs) - 1
	if len(out) == 0 || out[len(out) - 1].run != text do append(&out, Spaced_Seg{run = text})
	last := &out[len(out) - 1]
	w := make([]u16, len(last.w) + 1, context.temp_allocator)
	copy(w, last.w)
	w[len(last.w)] = 0x2026
	last.w = w
	return out[:]
}

// The lines, broken at `width` px when the label wraps, else at each "\n"; with max_lines no more,
// `cut` when there were.
spaced_label_lines :: proc(sl: ^Spaced_Label, h: ^Label_State, width: i32) -> (lines: []string, cut: bool) {
	if !h.label.wrap do return strings.split_lines(sl.full, context.temp_allocator), false
	return spaced_clamp(h, text_break_lines(sl.full, f64(width), sl, spaced_fit))
}

// The bytes of `s` that fit in `width` px.
@(private = "file")
spaced_fit :: proc(user: rawptr, s: string, width: f64) -> int {
	ends := spaced_ends((^Spaced_Label)(user), spaced_segs((^Spaced_Label)(user), s))
	fit := 0
	for fit < len(ends) && ends[fit] <= width + 1e-6 do fit += 1
	units := 0
	for r, i in s { // UTF-16 units back to bytes
		if units >= fit do return i
		units += r >= 0x10000 ? 2 : 1
	}
	return len(s)
}

// The natural size in px: the widest line by the line boxes (with max_lines, of those shown, the
// last with its ellipsis).
spaced_label_measure :: proc(label: win.HWND, h: ^Label_State) -> [2]i32 {
	dc := win.GetDC(label)
	defer win.ReleaseDC(label, dc)
	sl := spaced_label_begin(dc, label, h)
	defer spaced_label_end(sl)
	lines, cut := spaced_clamp(h, strings.split_lines(sl.full, context.temp_allocator))
	width: f64
	for line, i in lines {
		segs := spaced_segs(&sl, line)
		if cut && i == len(lines) - 1 do segs = spaced_cut(&sl, segs, max(int))
		if ends := spaced_ends(&sl, segs); len(ends) > 0 do width = max(width, ends[len(ends) - 1])
	}
	return {i32(math.ceil(width - 1e-6)), spaced_label_height(sl, len(lines))}
}

// One line at `x` px, its box's top `y` px, each run's piece in its font and colour (alpha 0:
// `color`), each character at its spaced position rounded to whole px.
@(private = "file")
spaced_draw :: proc(sl: ^Spaced_Label, segs: []Spaced_Seg, ends: []f64, x, y: f64, clip: ^win.RECT, color: win.COLORREF) {
	at := 0
	prev := i32(math.round(x))
	for sg in segs {
		if len(sg.w) == 0 do continue
		r := sl.runs[sg.run]
		dx := make([]i32, len(sg.w), context.temp_allocator)
		x0 := prev
		for i in 0 ..< len(sg.w) {
			next := i32(math.round(x + ends[at + i]))
			dx[i] = next - prev
			prev = next
		}
		at += len(sg.w)
		win.SelectObject(sl.dc, win.HGDIOBJ(r.font))
		win.SetTextColor(sl.dc, r.color.a > 0 ? colorref(r.color) : color)
		ExtTextOutW(sl.dc, x0, i32(math.round(y + r.top)), ETO_CLIPPED, clip, win.LPCWSTR(raw_data(sg.w)), u32(len(sg.w)), raw_data(dx))
	}
}

// Paints each line in its box on WM_CTLCOLORSTATIC's colour and brush, as the Static would; one
// line that does not wrap ends in an ellipsis when it is too wide, and so does the last of
// max_lines when there were more.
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
		color := GetTextColor(dc)
		sl := spaced_label_begin(dc, hwnd, h)
		defer spaced_label_end(sl)
		lines, cut := spaced_label_lines(&sl, h, rc.right)
		width := f64(rc.right)
		for line, i in lines {
			segs := spaced_segs(&sl, line)
			ends := spaced_ends(&sl, segs)
			lw := len(ends) > 0 ? ends[len(ends) - 1] : 0
			clamped := cut && i == len(lines) - 1
			if clamped || (lw > width + 1e-6 && len(lines) == 1 && !h.label.wrap) {
				ell := spaced_ends(&sl, spaced_cut(&sl, nil, 0))[0]
				k := 0
				for k < len(ends) && ends[k] + ell <= width + 1e-6 do k += 1
				if k > 0 && spaced_unit(segs, k - 1) >= 0xD800 && spaced_unit(segs, k - 1) < 0xDC00 do k -= 1 // not half a pair
				if clamped do for k > 0 && spaced_unit(segs, k - 1) == ' ' do k -= 1
				segs = spaced_cut(&sl, segs, k)
				ends = spaced_ends(&sl, segs)
				lw = ends[len(ends) - 1]
			}
			x: f64
			switch h.label.align {
			case .Start:
			case .Center: x = (width - lw) / 2
			case .End:    x = width - lw
			}
			spaced_draw(&sl, segs, ends, x, f64(i) * sl.box, &rc, color)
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
