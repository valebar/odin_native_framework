#+build windows
#+private
package nv

// Windows input backend: a single-line "Edit" control inside an "NVInput" container window.
// Edit caches its parent at creation and sends EN_CHANGE there, so like the list it needs a
// parent that Row / Column never re-parents. Enter produces no notification in a single-line
// Edit, so the control is subclassed to catch it (and to swallow the beep). `secure` is
// ES_PASSWORD (comctl32 v6 masks with a bullet), Keyboard.Number ES_NUMBER (digits only); the other
// keyboards have no desktop meaning. `lines` > 1: a multi-line Edit that wraps, `lines` lines
// high, where Return inserts a newline (its text has "\r\n", the app's "\n") and Tab still moves
// the focus; it has no cue banner, so the subclass draws the placeholder.

import "core:strings"
import win "core:sys/windows"

@(private = "file") DT_HINT_LINES :: win.DrawTextFormat(u32(win.DrawTextFormat.DT_WORDBREAK) | u32(win.DrawTextFormat.DT_NOPREFIX))

@(private)
_input_init :: proc(h: ^Input_State) {
	container := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_INPUT), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)

	style := win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.ES_AUTOHSCROLL
	if input_multi(h) do style = win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.WS_VSCROLL | win.ES_MULTILINE | win.ES_AUTOVSCROLL | win.ES_WANTRETURN
	if h.input.secure do style |= win.ES_PASSWORD
	if h.input.keyboard == .Number do style |= win.ES_NUMBER
	edit := win.CreateWindowExW(h.input.plain ? 0 : win.WS_EX_CLIENTEDGE, wstr("Edit"), wstr(input_crlf(h, h.input.text)), style,
		0, 0, 0, 0, container, nil, g_windows.hinstance, nil)
	win.SendMessageW(edit, win.WM_SETFONT, win.WPARAM(uintptr(style_font(h.input.style, g_windows.font))), 0)
	theme_control(edit)
	if h.input.placeholder != "" && !input_hint_drawn(h) do win.Edit_SetCueBannerText(edit, wstr(h.input.placeholder)) // a plain one draws its own (edit_subclass_proc)
	win.SetWindowSubclass(edit, edit_subclass_proc, 0, win.DWORD_PTR(uintptr(h)))

	h.root = View(container)
	h.field = rawptr(edit)
}

@(private)
_input_text :: proc(h: ^Input_State, allocator := context.allocator) -> string {
	edit := win.HWND(h.field)
	buf := make([]u16, win.GetWindowTextLengthW(edit) + 1, context.temp_allocator)
	n := win.GetWindowTextW(edit, raw_data(buf), i32(len(buf)))
	if !input_multi(h) {
		text, _ := win.utf16_to_utf8(buf[:n], allocator)
		return text
	}
	crlf, _ := win.utf16_to_utf8(buf[:n], context.temp_allocator)
	text, replaced := strings.replace_all(crlf, "\r\n", "\n", allocator)
	if !replaced do text = strings.clone(crlf, allocator)
	return text
}

@(private)
input_multi :: proc "contextless" (h: ^Input_State) -> bool {
	return h.input.lines > 1 && !h.input.secure
}

// Whether the subclass draws the placeholder: a plain field (the cue banner's grey is lost on a
// dark one) and a multi-line one (no cue banner).
@(private)
input_hint_drawn :: proc "contextless" (h: ^Input_State) -> bool {
	return h.input.plain || input_multi(h)
}

// A multi-line Edit's line breaks are "\r\n".
@(private)
input_crlf :: proc(h: ^Input_State, text: string) -> string {
	if !input_multi(h) || !strings.contains(text, "\n") do return text
	lf, _ := strings.replace_all(text, "\r\n", "\n", context.temp_allocator)
	crlf, _ := strings.replace_all(lf, "\n", "\r\n", context.temp_allocator)
	return crlf
}

@(private)
_input_set_text :: proc(h: ^Input_State, text: string) {
	win.SetWindowTextW(win.HWND(h.field), wstr(input_crlf(h, text))) // sends EN_CHANGE, muted by h.silent
}

// Natural size in px: one line of its font plus the client edge and a little padding, the height
// of a dialog edit box (`lines` lines for a multi-line one). The width is just a sensible default
// for a flex-0 input.
@(private)
input_measure :: proc "contextless" (container: win.HWND) -> [2]i32 {
	h := (^Input_State)(uintptr(win.GetWindowLongPtrW(container, win.GWLP_USERDATA)))
	lines := input_multi(h) ? i32(h.input.lines) : 1
	return {px(200), lines * font_height(control_font(win.HWND(h.field))) + px(7)}
}

@(private)
input_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	if msg == win.WM_CLOSE do return 0 // a multi-line Edit's Escape asks its parent to close
	h := (^Input_State)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
	if h == nil || h.field == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_SIZE:
		rc: win.RECT
		win.GetClientRect(hwnd, &rc)
		if h.input.plain && !input_multi(h) {
			// One line, centred: an edit draws its text at the top.
			eh := min(font_height(control_font(win.HWND(h.field))) + px(4), rc.bottom)
			win.MoveWindow(win.HWND(h.field), 0, (rc.bottom - eh) / 2, rc.right, eh, true)
		} else {
			win.MoveWindow(win.HWND(h.field), 0, 0, rc.right, rc.bottom, true)
		}
		return 0
	case win.WM_ERASEBKGND: // around the centred edit: input_set_fill's colour, else the container's
		if h.input.plain {
			rc: win.RECT
			win.GetClientRect(hwnd, &rc)
			win.FillRect(win.HDC(wparam), &rc, h.brush != nil ? win.HBRUSH(h.brush) : background_brush_of(hwnd))
			return 1
		}
	case win.WM_NCDESTROY:
		if h.brush != nil do win.DeleteObject(win.HGDIOBJ(h.brush))
		h.brush = nil
	case win.WM_CTLCOLOREDIT: // the text on the palette's surface; on white in a light dialog
		light := in_light_dialog(hwnd)
		p := light ? PALETTE_LIGHT : theme_palette()
		dc := win.HDC(wparam)
		win.SetTextColor(dc, colorref(h.input.style.color.a > 0 ? h.input.style.color : p.text))
		if h.input.plain && h.brush != nil { // on input_set_fill's colour
			win.SetBkColor(dc, colorref(h.fill))
			return win.LRESULT(uintptr(h.brush))
		}
		if h.input.plain { // on whatever its parent fills
			brush := background_brush_of(hwnd)
			win.SetBkColor(dc, brush_colorref(brush))
			return win.LRESULT(uintptr(brush))
		}
		win.SetBkColor(dc, colorref(light ? DIALOG_LIGHT : p.surface))
		return win.LRESULT(uintptr(light ? g_theme_windows.light : g_theme_windows.surface))
	case win.WM_COMMAND:
		if win.HWND(uintptr(lparam)) == win.HWND(h.field) && win.HIWORD(u32(wparam)) == win.EN_CHANGE {
			if input_hint_drawn(h) && h.input.placeholder != "" do win.InvalidateRect(win.HWND(h.field), nil, true) // the hint comes or goes
			input_notify(h, h.input.on_change)
			return 0
		}
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

@(private)
edit_subclass_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM, id: win.UINT_PTR, ref: win.DWORD_PTR) -> win.LRESULT {
	switch msg {
	case win.WM_GETDLGCODE: // Return is on_submit's (a multi-line field's newline), not the dialog manager's
		if m := (^win.MSG)(uintptr(lparam)); m != nil && m.wParam == win.VK_RETURN {
			return win.DefSubclassProc(hwnd, msg, wparam, lparam) | DLGC_WANTALLKEYS
		}
		if m := (^win.MSG)(uintptr(lparam)); m != nil && m.wParam == win.VK_TAB { // a multi-line Edit wants Tab: the focus moves
			return win.DefSubclassProc(hwnd, msg, wparam, lparam) & ~win.LRESULT(DLGC_WANTALLKEYS | DLGC_WANTTAB)
		}
	case win.WM_CHAR:
		if wparam == win.VK_RETURN && !input_multi((^Input_State)(uintptr(ref))) {
			h := (^Input_State)(uintptr(ref))
			context = h.ctx
			input_notify(h, h.input.on_submit)
			return 0 // the Edit would beep
		}
	case win.WM_PAINT: // a plain or multi-line field's hint (input_hint_drawn)
		h := (^Input_State)(uintptr(ref))
		if !input_hint_drawn(h) || h.input.placeholder == "" || win.GetWindowTextLengthW(hwnd) > 0 do break
		r := win.DefSubclassProc(hwnd, msg, wparam, lparam)
		context = h.ctx
		callback_enter()
		defer callback_exit()
		HideCaret(hwnd) // drawn outside BeginPaint: a shown caret would be painted over
		defer ShowCaret(hwnd)
		rc: win.RECT
		win.SendMessageW(hwnd, win.EM_GETRECT, 0, win.LPARAM(uintptr(&rc)))
		dc := win.GetDC(hwnd)
		old := win.SelectObject(dc, win.HGDIOBJ(uintptr(win.SendMessageW(hwnd, win.WM_GETFONT, 0, 0))))
		text := h.input.style.color.a > 0 ? h.input.style.color : (in_light_dialog(hwnd) ? PALETTE_LIGHT : theme_palette()).text
		bg := h.brush != nil ? h.fill : colorref_color(brush_colorref(background_brush_of(hwnd)))
		if !h.input.plain do bg = in_light_dialog(hwnd) ? DIALOG_LIGHT : theme_palette().surface // WM_CTLCOLOREDIT's
		hint := text * 0.6 + bg * 0.4 // Flutter's hint over the field
		hint.a = 1
		win.SetBkMode(dc, .TRANSPARENT)
		win.SetTextColor(dc, colorref(hint))
		win.DrawTextW(dc, wstr(h.input.placeholder), -1, &rc, input_multi(h) ? DT_HINT_LINES : DT_ROW)
		win.SelectObject(dc, old)
		win.ReleaseDC(hwnd, dc)
		return r
	case win.WM_NCDESTROY: // a popped page destroys its inputs; the subclass must go first
		RemoveWindowSubclass(hwnd, edit_subclass_proc, id)
	}
	return win.DefSubclassProc(hwnd, msg, wparam, lparam)
}

// The caret goes to the end unless everything is selected.
@(private)
_input_focus :: proc(h: ^Input_State, select_all: bool) {
	edit := win.HWND(h.field)
	win.SetFocus(edit)
	if select_all {
		win.SendMessageW(edit, win.EM_SETSEL, 0, -1)
	} else {
		n := win.GetWindowTextLengthW(edit)
		win.SendMessageW(edit, win.EM_SETSEL, win.WPARAM(n), win.LPARAM(n))
	}
}

// input_set_fill: a new brush, the box and the edit repainted on it.
@(private)
input_fill_changed :: proc(h: ^Input_State) {
	if h.brush != nil do win.DeleteObject(win.HGDIOBJ(h.brush))
	h.brush = h.fill.a > 0 ? rawptr(win.CreateSolidBrush(colorref(h.fill))) : nil
	win.InvalidateRect(win.HWND(h.root), nil, true)
	win.InvalidateRect(win.HWND(h.field), nil, true)
}

@(private)
brush_colorref :: proc "contextless" (b: win.HBRUSH) -> win.COLORREF {
	lb: win.LOGBRUSH
	win.GetObjectW(win.HANDLE(b), size_of(lb), &lb)
	return lb.lbColor
}

@(private)
colorref_color :: proc "contextless" (c: win.COLORREF) -> Color {
	v := u32(c)
	return {f32(v & 0xff) / 255, f32(v >> 8 & 0xff) / 255, f32(v >> 16 & 0xff) / 255, 1}
}

@(private)
_input_unfocus :: proc(h: ^Input_State) {
	windows_unfocus_within(win.HWND(h.field))
}

// The focus, or the one the inactive window gives back as it activates (g_windows.focus).
@(private)
_input_focused :: proc(h: ^Input_State) -> bool {
	edit := win.HWND(h.field)
	return windows_within(edit, win.GetFocus()) || windows_within(edit, g_windows.focus)
}
