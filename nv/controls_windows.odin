#+build windows
#+private
package nv

// Windows stock controls (controls.odin). Each control sits in a container window of its own
// (NVToggle, NVSelect, NVSlider, NVSegmented) that gets its notifications, like the button:
// Toggle a BS_AUTOCHECKBOX the container paints on NM_CUSTOMDRAW (the themed box, or a Fluent
// switch at the end, and the label in the palette's text: the dark theme leaves a checkbox's text
// black); Select a CBS_DROPDOWNLIST ComboBox; Slider a trackbar over integer positions; Segmented
// a row of painted key_buttons; the menu TrackPopupMenuEx, run from a message posted to a
// message-only window, so menu_show returns first. No menu icons or red text (that needs an
// owner-drawn menu).

import "base:runtime"
import "core:strings"
import win "core:sys/windows"

@(private = "file") BP_RADIOBUTTON :: 2
@(private = "file") BP_CHECKBOX :: 3
@(private = "file") TS_DRAW     :: 2
@(private = "file") TOGGLE_GAP  :: 8.0  // dp between the box or the switch and the label
@(private = "file") SWITCH_W    :: 40.0 // dp, Fluent's ToggleSwitch
@(private = "file") SWITCH_H    :: 20.0
@(private = "file") SEGMENT_PAD :: 16.0 // dp each side of a segment's title
@(private = "file") WM_NV_MENU  :: win.WM_APP + 4 // lparam: the ^Win_Menu

// The container's state pointer, stored at WM_NCCREATE.
@(private = "file")
control_userdata :: proc "contextless" (hwnd: win.HWND, msg: win.UINT, lparam: win.LPARAM) -> rawptr {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	return rawptr(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
}

@(private = "file")
control_container :: proc(class: string, h: rawptr) -> win.HWND {
	return win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(class), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
}

// EnableWindow, moving the focus on first: a disabled window keeps the focus it had.
@(private = "file")
control_enable :: proc(c: win.HWND, enabled: bool) {
	if !enabled && win.GetFocus() == c {
		next := GetNextDlgTabItem(g_windows.parking, c, false)
		win.SetFocus(next != nil && next != c ? next : g_windows.parking)
	}
	win.EnableWindow(c, win.BOOL(enabled))
	win.InvalidateRect(c, nil, false)
}

// The palette a control paints with: the light one inside a light dialog (the accent kept).
@(private = "file")
control_palette :: proc(hwnd: win.HWND) -> Palette {
	pal := theme_palette()
	if in_light_dialog(hwnd) {
		accent := pal.accent
		pal = PALETTE_LIGHT
		pal.accent = accent
	}
	return pal
}

// A painted child's back buffer, on the background around it.
@(private = "file") Mem_Paint :: struct {
	dc:   win.HDC,
	bmp:  win.HBITMAP,
	old:  win.HGDIOBJ,
	bits: rawptr,
	bg:   win.HBRUSH,
}

@(private = "file")
mem_begin :: proc(kp: Key_Button_Paint) -> (m: Mem_Paint) {
	m.dc = win.CreateCompatibleDC(kp.dc)
	m.bmp = dib_section(kp.rc.right, kp.rc.bottom, &m.bits)
	m.old = win.SelectObject(m.dc, win.HGDIOBJ(m.bmp))
	m.bg = background_brush_of(win.GetParent(kp.button))
	rc := kp.rc
	win.FillRect(m.dc, &rc, m.bg)
	win.SetBkMode(m.dc, .TRANSPARENT)
	return
}

// Copies it out; `fade`: 38% over the background (Material's disabled).
@(private = "file")
mem_end :: proc(m: ^Mem_Paint, kp: Key_Button_Paint, fade: bool) {
	rc := kp.rc
	if fade && m.bits != nil {
		GdiFlush()
		base := colorref_color(brush_colorref(m.bg))
		under := [3]f32{base.b, base.g, base.r} * 255
		pixels := ([^][4]u8)(m.bits)[:rc.right * rc.bottom]
		for &p in pixels do for i in 0 ..< 3 do p[i] = u8(under[i] + (f32(p[i]) - under[i]) * 0.38 + 0.5)
	}
	win.BitBlt(kp.dc, 0, 0, rc.right, rc.bottom, m.dc, 0, 0, win.SRCCOPY)
	win.SelectObject(m.dc, m.old)
	win.DeleteObject(win.HGDIOBJ(m.bmp))
	win.DeleteDC(m.dc)
}

@(private = "file") DT_LABEL :: win.DrawTextFormat(u32(win.DrawTextFormat.DT_SINGLELINE) | u32(win.DrawTextFormat.DT_VCENTER) | u32(win.DrawTextFormat.DT_NOPREFIX) | u32(win.DrawTextFormat.DT_END_ELLIPSIS))

// Natural sizes in px (flex_windows.odin's measure).
@(private)
control_measure :: proc(hwnd: win.HWND) -> [2]i32 {
	p := rawptr(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
	if p == nil do return {}
	switch class_name(hwnd) {
	case CLASS_TOGGLE:    return toggle_measure((^Toggle_State)(p))
	case CLASS_SELECT:    return select_measure((^Select_State)(p))
	case CLASS_SLIDER:    return {px(160), px(32)}
	case CLASS_SEGMENTED: return segmented_measure((^Segmented_State)(p))
	}
	return {}
}

// ---- Toggle ----

_toggle_init :: proc(h: ^Toggle_State) {
	box := control_container(CLASS_TOGGLE, h)
	kind := u32(h.toggle.kind == .Radio ? win.BS_AUTORADIOBUTTON : win.BS_AUTOCHECKBOX) // alone in its box: no group
	b := win.CreateWindowExW(0, wstr("Button"), wstr(h.toggle.label), win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | kind,
		0, 0, 0, 0, box, nil, g_windows.hinstance, nil)
	win.SendMessageW(b, win.WM_SETFONT, win.WPARAM(uintptr(style_font(h.toggle.style, g_windows.font))), 0)
	theme_control(b)
	h.root, h.control = View(box), rawptr(b)
	_toggle_update(h, ~{})
}

_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	b := win.HWND(h.control)
	if .On in parts do win.SendMessageW(b, win.BM_SETCHECK, h.toggle.on ? win.BST_CHECKED : 0, 0)
	if .Enabled in parts do control_enable(b, !h.disabled)
	win.InvalidateRect(b, nil, false)
}

// The theme's part for a checkbox or a radio.
@(private = "file")
toggle_part :: proc(h: ^Toggle_State) -> i32 {
	return h.toggle.kind == .Radio ? BP_RADIOBUTTON : BP_CHECKBOX
}

// The box's or the radio's (the theme's part size) or the switch's size in px.
@(private = "file")
toggle_mark :: proc(h: ^Toggle_State, b: win.HWND, dc: win.HDC) -> [2]i32 {
	if h.toggle.kind == .Switch do return {px(SWITCH_W), px(SWITCH_H)}
	if theme := win.GetWindowTheme(b); theme != nil {
		sz: win.SIZE
		if GetThemePartSize(theme, dc, toggle_part(h), 1, nil, TS_DRAW, &sz) == 0 && sz.cx > 0 do return {sz.cx, sz.cy}
	}
	return {px(13), px(13)}
}

@(private = "file")
toggle_measure :: proc(h: ^Toggle_State) -> [2]i32 {
	b := win.HWND(h.control)
	font := control_font(b)
	dc := win.GetDC(b)
	defer win.ReleaseDC(b, dc)
	mark := toggle_mark(h, b, dc)
	text := h.toggle.label != "" ? gdi_text_size(dc, font, h.toggle.label).cx + px(2) : 0 // + the focus rect
	gap := text > 0 ? px(TOGGLE_GAP) : 0
	return {mark.x + gap + text + px(1), max(mark.y, font_height(font)) + px(8)}
}

// The box or the radio (themed) at the start or the switch at the end, the label, and the focus cue around the
// label (the switch without one).
@(private = "file")
toggle_draw :: proc(h: ^Toggle_State, kp: Key_Button_Paint, state: win.UINT) {
	rc := kp.rc
	if rc.right <= 0 || rc.bottom <= 0 do return
	m := mem_begin(kp)
	pal := control_palette(kp.button)
	on := win.SendMessageW(kp.button, win.BM_GETCHECK, 0, 0) == win.BST_CHECKED
	disabled := h.disabled || state & win.CDIS_DISABLED != 0
	pressed := state & win.CDIS_SELECTED != 0
	hot := state & win.CDIS_HOT != 0
	mark := toggle_mark(h, kp.button, m.dc)
	text := win.RECT{0, 0, rc.right, rc.bottom}
	focus := win.RECT{}
	if h.toggle.kind != .Switch {
		y := (rc.bottom - mark.y) / 2
		box := win.RECT{0, y, mark.x, y + mark.y}
		if theme := win.GetWindowTheme(kp.button); theme != nil {
			s := on ? 5 : 1 // CBS_ / RBS_UNCHECKEDNORMAL, CHECKEDNORMAL, then HOT, PRESSED, DISABLED
			switch {
			case disabled: s += 3
			case pressed:  s += 2
			case hot:      s += 1
			}
			DrawThemeBackground(theme, m.dc, toggle_part(h), i32(s), &box, nil)
		} else if h.toggle.kind == .Radio {
			radio_draw(m.dc, box, on, on ? pal.accent : pal.secondary_text)
		} else {
			frame := win.CreateSolidBrush(colorref(on ? pal.accent : pal.secondary_text))
			win.FrameRect(m.dc, &box, frame)
			if on {
				inner := win.RECT{box.left + px(3), box.top + px(3), box.right - px(3), box.bottom - px(3)}
				win.FillRect(m.dc, &inner, frame)
			}
			win.DeleteObject(win.HGDIOBJ(frame))
		}
		text.left = mark.x + px(TOGGLE_GAP)
	} else {
		x := rc.right - mark.x - px(1)
		switch_draw(m.dc, x, (rc.bottom - mark.y) / 2, on, hot || pressed, disabled, pal)
		text.right = x - px(TOGGLE_GAP)
		focus = {x - px(2), (rc.bottom - mark.y) / 2 - px(2), x + mark.x + px(1), (rc.bottom + mark.y) / 2 + px(2)}
	}
	font := control_font(kp.button)
	if h.toggle.label != "" {
		color := h.toggle.style.color.a > 0 ? h.toggle.style.color : (disabled ? pal.secondary_text : pal.text)
		old := win.SelectObject(m.dc, win.HGDIOBJ(font))
		win.SetTextColor(m.dc, colorref(color))
		win.DrawTextW(m.dc, wstr(h.toggle.label), -1, &text, DT_LABEL)
		win.SelectObject(m.dc, old)
		w := min(gdi_text_size(m.dc, font, h.toggle.label).cx, text.right - text.left)
		fh := font_height(font)
		focus = {text.left - px(1), (rc.bottom - fh) / 2 - px(1), text.left + w + px(1), (rc.bottom + fh) / 2 + px(1)}
	}
	if state & win.CDIS_FOCUS != 0 && state & win.CDIS_SHOWKEYBOARDCUES != 0 && focus.right > focus.left {
		win.SetTextColor(m.dc, colorref(pal.text))
		DrawFocusRect(m.dc, &focus)
	}
	mem_end(&m, kp, false)
}

// Fluent's ToggleSwitch at (x, y): a pill, outlined when off and filled with the accent when on,
// its knob at the start or the end, a little larger under the mouse.
@(private = "file")
switch_draw :: proc(dc: win.HDC, x, y: i32, on, hot, disabled: bool, pal: Palette) {
	g: GpGraphics
	GdipCreateFromHDC(dc, &g)
	defer GdipDeleteGraphics(g)
	GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
	w, hh := f32(px(SWITCH_W)), f32(px(SWITCH_H))
	fx, fy := f32(x) - 0.5, f32(y) - 0.5 // pixel centres sit on whole coordinates
	alpha: f32 = disabled ? 0.38 : 1
	line := pal.secondary_text
	line.a = alpha
	if on {
		fill := pal.accent
		fill.a = alpha
		path := rounded_rect_path(fx, fy, w, hh, hh / 2)
		brush := with_brush(fill)
		GdipFillPath(g, brush, path)
		GdipDeleteBrush(brush)
		GdipDeletePath(path)
	} else {
		bw := f32(max(px(1), 1))
		path := rounded_rect_path(fx + bw / 2, fy + bw / 2, w - bw, hh - bw, (hh - bw) / 2)
		pen := with_pen(line, f64(bw))
		GdipDrawPath(g, pen, path)
		GdipDeletePen(pen)
		GdipDeletePath(path)
	}
	d := f32(px(hot && !disabled ? 14 : 12))
	cx := on ? fx + w - hh / 2 : fx + hh / 2
	knob := on ? Color{1, 1, 1, alpha} : line
	brush := with_brush(knob)
	GdipFillEllipse(g, brush, cx - d / 2, fy + (hh - d) / 2, d, d)
	GdipDeleteBrush(brush)
}

// An unthemed radio: a ring, a dot inside while on.
@(private = "file")
radio_draw :: proc(dc: win.HDC, box: win.RECT, on: bool, color: Color) {
	g: GpGraphics
	GdipCreateFromHDC(dc, &g)
	defer GdipDeleteGraphics(g)
	GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
	x, y, d := f32(box.left) - 0.5, f32(box.top) - 0.5, f32(box.right - box.left)
	bw := f32(max(px(1), 1))
	pen := with_pen(color, f64(bw))
	GdipDrawEllipse(g, pen, x + bw / 2, y + bw / 2, d - bw, d - bw)
	GdipDeletePen(pen)
	if on {
		brush := with_brush(color)
		GdipFillEllipse(g, brush, x + d / 4, y + d / 4, d / 2, d / 2)
		GdipDeleteBrush(brush)
	}
}

toggle_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	h := (^Toggle_State)(control_userdata(hwnd, msg, lparam))
	if h == nil || h.control == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx
	b := win.HWND(h.control)
	switch msg {
	case win.WM_SIZE:
		win.MoveWindow(b, 0, 0, i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam)), true)
		return 0
	case win.WM_ERASEBKGND:
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_CTLCOLORSTATIC:
		return win.LRESULT(uintptr(background_brush_of(hwnd)))
	case win.WM_NOTIFY:
		if kp, ok := key_button_paint(lparam); ok && kp.button == b {
			toggle_draw(h, kp, (^win.NMCUSTOMDRAW)(uintptr(lparam)).uItemState)
			return win.CDRF_SKIPDEFAULT
		}
	case win.WM_COMMAND:
		if win.HWND(uintptr(lparam)) == b && win.HIWORD(u32(wparam)) == win.BN_CLICKED {
			callback_enter()
			defer callback_exit()
			toggle_notify(h, win.SendMessageW(b, win.BM_GETCHECK, 0, 0) == win.BST_CHECKED)
			_toggle_update(h, {.On}) // the app may have set it back
			return 0
		}
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// ---- Select ----

_select_init :: proc(h: ^Select_State) {
	box := control_container(CLASS_SELECT, h)
	cb := win.CreateWindowExW(0, wstr("ComboBox"), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.WS_VSCROLL | win.CBS_DROPDOWNLIST | win.CBS_HASSTRINGS,
		0, 0, 0, px(200), box, nil, g_windows.hinstance, nil)
	win.SendMessageW(cb, win.WM_SETFONT, win.WPARAM(uintptr(style_font(h.select.style, g_windows.font))), 0)
	theme_control(cb)
	h.root, h.control = View(box), rawptr(cb)
	_select_update(h, ~{})
}

_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	cb := win.HWND(h.control)
	if .Options in parts {
		win.SendMessageW(cb, win.CB_RESETCONTENT, 0, 0)
		for o in h.select.options do win.SendMessageW(cb, win.CB_ADDSTRING, 0, win.LPARAM(uintptr(rawptr(wstr(o)))))
	}
	if .Selected in parts || .Options in parts do win.SendMessageW(cb, win.CB_SETCURSEL, win.WPARAM(uintptr(h.select.selected)), 0) // -1: none
	if .Enabled in parts do control_enable(cb, !h.disabled)
}

// The widest option, the arrow and the padding; the closed field's height (the window's: the
// list it drops is a popup of its own).
@(private = "file")
select_measure :: proc(h: ^Select_State) -> [2]i32 {
	cb := win.HWND(h.control)
	font := control_font(cb)
	dc := win.GetDC(cb)
	defer win.ReleaseDC(cb, dc)
	w: i32
	for o in h.select.options do w = max(w, gdi_text_size(dc, font, o).cx)
	rc: win.RECT
	win.GetWindowRect(cb, &rc)
	arrow := win.GetSystemMetricsForDpi(win.SM_CXVSCROLL, g_windows.dpi)
	return {max(w + arrow + px(20), px(80)), rc.bottom - rc.top}
}

select_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	h := (^Select_State)(control_userdata(hwnd, msg, lparam))
	if h == nil || h.control == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx
	cb := win.HWND(h.control)
	switch msg {
	case win.WM_SIZE: // the height asked for includes the dropped list's
		win.MoveWindow(cb, 0, 0, i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam)) + px(240), true)
		return 0
	case win.WM_ERASEBKGND:
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_CTLCOLORLISTBOX, win.WM_CTLCOLOREDIT: // the dropped list on the palette's surface
		light := in_light_dialog(hwnd)
		p := light ? PALETTE_LIGHT : theme_palette()
		dc := win.HDC(wparam)
		win.SetTextColor(dc, colorref(h.select.style.color.a > 0 ? h.select.style.color : p.text))
		win.SetBkColor(dc, colorref(light ? DIALOG_LIGHT : p.surface))
		return win.LRESULT(uintptr(light ? g_theme_windows.light : g_theme_windows.surface))
	case win.WM_COMMAND:
		if win.HWND(uintptr(lparam)) != cb do break
		switch win.HIWORD(u32(wparam)) {
		case win.CBN_SELCHANGE, win.CBN_SELENDOK: // SELENDOK: a pick that closes the list, the current item's too
			callback_enter()
			defer callback_exit()
			i := int(win.SendMessageW(cb, win.CB_GETCURSEL, 0, 0))
			if win.HIWORD(u32(wparam)) == win.CBN_SELENDOK do select_pick_notify(h, i)
			else do select_notify(h, i)
			return 0
		}
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// ---- Slider ----

// The trackbar's positions: one per step, else 1000.
@(private = "file")
slider_positions :: proc "contextless" (s: ^Slider) -> i32 {
	if s.step > 0 do return max(i32((s.max - s.min) / s.step + 0.5), 1)
	return 1000
}

_slider_init :: proc(h: ^Slider_State) {
	icc := win.INITCOMMONCONTROLSEX{size_of(win.INITCOMMONCONTROLSEX), win.ICC_BAR_CLASSES}
	win.InitCommonControlsEx(&icc)
	box := control_container(CLASS_SLIDER, h)
	n := slider_positions(&h.slider)
	few := h.slider.step > 0 && n <= 10
	tb := win.CreateWindowExW(0, wstr(win.TRACKBAR_CLASS), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | (few ? win.TBS_AUTOTICKS : win.TBS_NOTICKS | win.TBS_BOTH),
		0, 0, 0, 0, box, nil, g_windows.hinstance, nil)
	win.SendMessageW(tb, win.TBM_SETRANGEMIN, 0, 0)
	win.SendMessageW(tb, win.TBM_SETRANGEMAX, 1, win.LPARAM(n))
	win.SendMessageW(tb, win.TBM_SETLINESIZE, 0, win.LPARAM(h.slider.step > 0 ? 1 : 10))
	win.SendMessageW(tb, win.TBM_SETPAGESIZE, 0, win.LPARAM(max(n / 10, 1)))
	if few do win.SendMessageW(tb, win.TBM_SETTICFREQ, 1, 0)
	h.root, h.control = View(box), rawptr(tb)
	_slider_update(h, ~{})
}

_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	tb := win.HWND(h.control)
	if .Value in parts { // TBM_SETPOS sends no WM_HSCROLL
		s := &h.slider
		pos := i32((s.value - s.min) / (s.max - s.min) * f64(slider_positions(s)) + 0.5)
		win.SendMessageW(tb, win.TBM_SETPOS, 1, win.LPARAM(pos))
	}
	if .Enabled in parts do control_enable(tb, !h.disabled)
}

// Fluent's track: a rounded line, in the accent up to the thumb's centre.
@(private = "file")
slider_channel :: proc(h: ^Slider_State, cd: ^win.NMCUSTOMDRAW) {
	tb := win.HWND(h.control)
	pal := control_palette(tb)
	thumb: win.RECT
	win.SendMessageW(tb, win.TBM_GETTHUMBRECT, 0, win.LPARAM(uintptr(&thumb)))
	rc := cd.rc
	t := f32(px(4))
	y := f32(rc.top + rc.bottom) / 2 - t / 2 - 0.5
	x0, x1, xm := f32(rc.left) - 0.5, f32(rc.right) - 0.5, f32(thumb.left + thumb.right) / 2
	track, fill := pal.secondary_text, pal.accent
	if h.disabled {
		track.a, fill = 0.38, pal.secondary_text
		fill.a = 0.38
	}
	g: GpGraphics
	GdipCreateFromHDC(cd.hdc, &g)
	defer GdipDeleteGraphics(g)
	GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
	for part in ([2][3]f32{{x0, x1, 0}, {x0, xm, 1}}) {
		if part[1] <= part[0] do continue
		path := rounded_rect_path(part[0], y, part[1] - part[0], t, t / 2)
		brush := with_brush(part[2] > 0 ? fill : track)
		GdipFillPath(g, brush, path)
		GdipDeleteBrush(brush)
		GdipDeletePath(path)
	}
}

slider_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	h := (^Slider_State)(control_userdata(hwnd, msg, lparam))
	if h == nil || h.control == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx
	tb := win.HWND(h.control)
	switch msg {
	case win.WM_SIZE:
		win.MoveWindow(tb, 0, 0, i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam)), true)
		return 0
	case win.WM_ERASEBKGND:
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_CTLCOLORSTATIC: // the trackbar's background
		brush := background_brush_of(hwnd)
		win.SetBkColor(win.HDC(wparam), brush_colorref(brush))
		return win.LRESULT(uintptr(brush))
	case win.WM_NOTIFY: // the channel is ours (the themed one stays light in dark mode)
		cd := (^win.NMCUSTOMDRAW)(uintptr(lparam))
		if cd.hdr.hwndFrom != tb || cd.hdr.code != NM_CUSTOMDRAW do break
		if cd.dwDrawStage == win.CDDS_PREPAINT do return win.CDRF_NOTIFYITEMDRAW
		if cd.dwDrawStage == win.CDDS_ITEMPREPAINT && cd.dwItemSpec == TBCD_CHANNEL {
			slider_channel(h, cd)
			return win.CDRF_SKIPDEFAULT
		}
	case win.WM_HSCROLL:
		// A drag: TB_THUMBTRACK per move, then TB_THUMBPOSITION and TB_ENDTRACK. A click on the
		// channel or a key: page or line steps, then TB_ENDTRACK.
		if win.HWND(uintptr(lparam)) != tb do break
		s := &h.slider
		pos := f64(win.SendMessageW(tb, win.TBM_GETPOS, 0, 0))
		callback_enter()
		defer callback_exit()
		slider_notify(h, s.min + pos / f64(slider_positions(s)) * (s.max - s.min), win.LOWORD(u32(wparam)) == TB_ENDTRACK)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// ---- Segmented ----

_segmented_init :: proc(h: ^Segmented_State) {
	box := control_container(CLASS_SEGMENTED, h)
	for o, i in h.segmented.options {
		b := key_button(box, o, i)
		win.SendMessageW(b, win.WM_SETFONT, win.WPARAM(uintptr(g_windows.font)), 0)
		append(&h.cells, rawptr(b))
	}
	h.root, h.control = View(box), rawptr(box)
	_segmented_update(h, ~{})
}

_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	if .Enabled in parts do for c in h.cells do control_enable(win.HWND(c), !h.disabled)
	win.RedrawWindow(win.HWND(h.root), nil, nil, .RDW_INVALIDATE | .RDW_ALLCHILDREN)
}

// Equal segments, each the widest title padded.
@(private = "file")
segmented_measure :: proc(h: ^Segmented_State) -> [2]i32 {
	box := win.HWND(h.root)
	dc := win.GetDC(box)
	defer win.ReleaseDC(box, dc)
	w: i32
	for o in h.segmented.options do w = max(w, gdi_text_size(dc, g_windows.font, o).cx)
	n := i32(len(h.segmented.options))
	return {n * (w + 2 * px(SEGMENT_PAD)), max(px(32), g_windows.font_h + px(12))}
}

// One segment: its part of the outlined row (one rounded outline across the segments, a line
// before each but the first), filled with the accent when selected, its state layer and title.
@(private = "file")
segmented_draw :: proc(h: ^Segmented_State, kp: Key_Button_Paint) {
	i := kp.id
	rc := kp.rc
	n := i32(len(h.segmented.options))
	if i >= int(n) || rc.right <= 0 || rc.bottom <= 0 do return
	m := mem_begin(kp)
	pal := control_palette(kp.button)
	total := window_size(win.HWND(h.root)).x
	x0 := total * i32(i) / n
	selected := i == h.segmented.selected

	g: GpGraphics
	GdipCreateFromHDC(m.dc, &g)
	GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
	bw := f32(max(px(1), 1))
	path := rounded_rect_path(f32(-x0) + bw / 2 - 0.5, bw / 2 - 0.5, f32(total) - bw, f32(rc.bottom) - bw, f32(px(4)))
	layer := selected ? Color{1, 1, 1, kp.ink} : Color{pal.text.r, pal.text.g, pal.text.b, kp.ink}
	for c in ([2]Color{selected ? pal.accent : Color{}, layer}) do if c.a > 0 {
		brush := with_brush(c)
		GdipFillPath(g, brush, path)
		GdipDeleteBrush(brush)
	}
	pen := with_pen(pal.secondary_text, f64(bw))
	GdipDrawPath(g, pen, path)
	if i > 0 do GdipDrawLine(g, pen, bw / 2 - 0.5, 0, bw / 2 - 0.5, f32(rc.bottom))
	GdipDeletePen(pen)
	GdipDeletePath(path)
	GdipDeleteGraphics(g)

	t := win.RECT{px(4), 0, rc.right - px(4), rc.bottom}
	old := win.SelectObject(m.dc, win.HGDIOBJ(g_windows.font))
	win.SetTextColor(m.dc, colorref(selected ? Color{1, 1, 1, 1} : pal.text))
	flags := u32(DT_LABEL) | u32(win.DrawTextFormat.DT_CENTER)
	win.DrawTextW(m.dc, wstr(h.segmented.options[i]), -1, &t, win.DrawTextFormat(flags))
	win.SelectObject(m.dc, old)
	mem_end(&m, kp, h.disabled)
}

segmented_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	h := (^Segmented_State)(control_userdata(hwnd, msg, lparam))
	if h == nil || h.control == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx
	switch msg {
	case win.WM_ERASEBKGND: // the segments cover every pixel
		return 1
	case win.WM_SIZE:
		w, hgt := i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam))
		n := i32(len(h.cells))
		for c, i in h.cells {
			x0, x1 := w * i32(i) / n, w * i32(i + 1) / n
			win.MoveWindow(win.HWND(c), x0, 0, x1 - x0, hgt, true)
		}
		return 0
	case win.WM_NOTIFY:
		if kp, ok := key_button_paint(lparam); ok {
			segmented_draw(h, kp)
			return win.CDRF_SKIPDEFAULT
		}
	case win.WM_COMMAND:
		if win.HIWORD(u32(wparam)) != win.BN_CLICKED do break
		callback_enter()
		defer callback_exit()
		segmented_notify(h, int(win.LOWORD(u32(wparam))))
		// the window outlives a pop from on_change until WM_NV_DESTROY
		win.RedrawWindow(hwnd, nil, nil, .RDW_INVALIDATE | .RDW_ALLCHILDREN)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// ---- Menu ----

// The native side of a shown menu. It outlives the Menu_State when the core closes the menu while
// it is queued or tracking: `closed` then keeps the state from being touched.
@(private = "file") Win_Menu :: struct {
	h:        ^Menu_State,
	menu:     win.HMENU,
	closed:   bool,
	tracking: bool,
	ctx:      runtime.Context,
}

@(private = "file") g_menu_host: win.HWND // message-only: runs the menus posted to it

_menu_show :: proc(h: ^Menu_State) {
	if g_menu_host == nil {
		g_menu_host = win.CreateWindowExW(0, wstr(CLASS_MENU_HOST), nil, 0, 0, 0, 0, 0, win.HWND_MESSAGE, nil, g_windows.hinstance, nil)
	}
	m := new(Win_Menu, nv_heap())
	m.h, m.ctx = h, context
	m.menu = win.CreatePopupMenu()
	for it, i in h.menu.items {
		title, _ := strings.replace_all(it.title, "&", "&&", context.temp_allocator) // no mnemonics
		// Done is how apps mark the current option: the menu's own check mark (no other icons, no red).
		flags: win.UINT = win.MF_STRING | (it.disabled ? win.MF_GRAYED : 0) | (it.checked || it.icon == .Done ? win.MF_CHECKED : 0)
		win.AppendMenuW(m.menu, flags, win.UINT_PTR(i + 1), wstr(title))
	}
	h.native = m
	win.PostMessageW(g_menu_host, WM_NV_MENU, 0, win.LPARAM(uintptr(m)))
}

_menu_close :: proc(h: ^Menu_State) {
	m := (^Win_Menu)(h.native)
	if m == nil do return
	h.native = nil
	m.closed = true
	m.h = nil
	if m.tracking do EndMenu() // TrackPopupMenuEx returns once this message is handled; menu_track frees m
}

// Pops the menu up below the anchor's rect (above it when there is no room), outside any callback:
// TrackPopupMenuEx runs its own loop until the menu goes.
@(private = "file")
menu_track :: proc(m: ^Win_Menu) {
	context = m.ctx
	picked := -1
	if !m.closed {
		h := m.h
		r := h.rect
		pts := [2]win.POINT{{px(r.x), px(r.y)}, {px(r.x + r.w), px(r.y + r.h)}}
		MapWindowPoints(win.HWND(h.anchor), nil, &pts[0], 2)
		params := TPMPARAMS{cbSize = size_of(TPMPARAMS), rcExclude = {pts[0].x, pts[0].y, pts[1].x, pts[1].y}}
		// An anchor in the window's right half opens the menu leftwards, ending at its right edge:
		// Windows only keeps a menu inside the monitor, not the window.
		root: win.RECT
		win.GetWindowRect(GetAncestor(win.HWND(h.anchor), GA_ROOT), &root)
		right := pts[0].x + pts[1].x > root.left + root.right
		m.tracking = true
		cmd := TrackPopupMenuEx(m.menu, win.TPM_RETURNCMD | (right ? win.TPM_RIGHTALIGN : win.TPM_LEFTALIGN) | win.TPM_TOPALIGN | win.TPM_VERTICAL,
			right ? pts[1].x : pts[0].x, pts[1].y, g_windows.parking, &params)
		m.tracking = false
		picked = int(cmd) - 1 // 0: dismissed
	}
	if !m.closed {
		m.closed = true
		h := m.h
		h.native = nil
		callback_enter()
		menu_notify(h, picked)
		callback_exit()
	}
	win.DestroyMenu(m.menu)
	free(m, nv_heap())
}

menu_host_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == WM_NV_MENU {
		context = g_windows.ctx
		menu_track((^Win_Menu)(uintptr(lparam)))
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}
