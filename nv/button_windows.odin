#+build windows
#+private
package nv

// Windows button backend: a "Button" push button inside an "NVButton" container window, which
// gets its BN_CLICKED. Like the list and the input, the control keeps a parent that Row / Column
// never re-parents, so its notifications always reach the handle.
//
// A plain Default button is the themed system button. The other kinds, and a Default one with an
// icon or a color, stay BS_PUSHBUTTON (focus, Space / Enter through the dialog manager, hover, an
// accessible name) but the container paints them on NM_CUSTOMDRAW (button_draw): Filled / Text /
// Outlined with GDI+ and a state layer like the FAB, Icon as a round state layer alone, Default as
// the theme's push button, then the Segoe MDL2 glyph and the title. A disabled button is
// EnableWindow(false), painted faded.

import win "core:sys/windows"

@(private = "file") BP_PUSHBUTTON :: 1
@(private = "file") PBS_NORMAL    :: 1
@(private = "file") PBS_HOT       :: 2
@(private = "file") PBS_PRESSED   :: 3
@(private = "file") PBS_DISABLED  :: 4
@(private = "file") PBS_DEFAULTED :: 5

@(private = "file") BUTTON_PAD    :: 16.0 // dp each side of a painted kind's content
@(private = "file") BUTTON_GAP    :: 8.0  // dp between the glyph and the title
@(private = "file") BUTTON_RADIUS :: 4.0  // dp, Fluent's control corners

// MDL2 fonts at a button font's em, by lfHeight.
@(private = "file") g_button_icon_fonts: map[i32]win.HFONT

@(private)
_button_init :: proc(h: ^Button_State) {
	container := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_BUTTON), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)

	button := win.CreateWindowExW(0, wstr("Button"), wstr(h.button.title),
		win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.BS_PUSHBUTTON,
		0, 0, 0, 0, container, nil, g_windows.hinstance, nil)
	win.SendMessageW(button, win.WM_SETFONT, win.WPARAM(uintptr(style_font(h.button.style, g_windows.font))), 0)
	theme_control(button)

	h.root = View(container)
	h.control = rawptr(button)
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	button := win.HWND(h.control)
	if .Title in parts do win.SetWindowTextW(button, wstr(h.button.title)) // the core measures the new title
	if .Enabled in parts {
		if h.disabled && win.GetFocus() == button { // a disabled window keeps the focus it had
			next := GetNextDlgTabItem(g_windows.parking, button, false)
			win.SetFocus(next != nil && next != button ? next : g_windows.parking)
		}
		win.EnableWindow(button, win.BOOL(!h.disabled))
		win.InvalidateRect(button, nil, false)
	}
	if .Color in parts do win.InvalidateRect(button, nil, false)
}

// Whether the container paints the button (see the top of the file).
@(private = "file")
button_painted :: proc "contextless" (h: ^Button_State) -> bool {
	b := &h.button
	return b.kind != .Default || b.icon != .None || b.color.a > 0 || b.style.color.a > 0
}

// The icon's glyph, "" for none (no icon, no MDL2 glyph for it, or no icon font).
@(private = "file")
button_glyph :: proc "contextless" (h: ^Button_State) -> string {
	return g_windows.icon_font != nil ? mdl2_glyphs[h.button.icon] : ""
}

// Segoe MDL2 Assets at the em of `font`, or `height` px when given.
@(private = "file")
button_icon_font :: proc(font: win.HFONT, height: i32 = 0) -> win.HFONT {
	lf, icon: win.LOGFONTW
	win.GetObjectW(win.HANDLE(font), size_of(lf), &lf)
	if height > 0 do lf.lfHeight = -height
	if f, ok := g_button_icon_fonts[lf.lfHeight]; ok do return f
	win.GetObjectW(win.HANDLE(g_windows.icon_font), size_of(icon), &icon)
	icon.lfHeight = lf.lfHeight
	icon.lfQuality = win.ANTIALIASED_QUALITY // ClearType fringes a colored glyph
	f := win.CreateFontIndirectW(&icon)
	if g_button_icon_fonts == nil do g_button_icon_fonts = make(map[i32]win.HFONT, nv_heap())
	g_button_icon_fonts[lf.lfHeight] = f
	return f
}

// An Icon button's glyph height in px (Material's 24, or the style's size); 0: the title's em.
@(private = "file")
button_icon_px :: proc(h: ^Button_State) -> i32 {
	if h.button.kind != .Icon do return 0
	return px(h.button.style.size > 0 ? h.button.style.size : 24)
}

// The glyph's and the title's widths in px, and the gap between them.
@(private = "file")
button_content :: proc(h: ^Button_State, dc: win.HDC, font: win.HFONT) -> (glyph, title, gap: i32) {
	if g := button_glyph(h); g != "" do glyph = gdi_text_size(dc, button_icon_font(font, button_icon_px(h)), g).cx
	if h.button.title != "" do title = gdi_text_size(dc, font, h.button.title).cx
	if glyph > 0 && title > 0 do gap = px(BUTTON_GAP)
	return
}

// Natural size in px: the themed ideal size plus some horizontal padding, at least the 75px of a
// dialog button, and the 23px dialog button height at 96 DPI (for the message font; another
// font gets its line height plus the same padding). A painted kind: its content padded, at
// least 64px; a Default one with a glyph: the ideal size plus the glyph.
@(private)
button_measure :: proc(container: win.HWND) -> [2]i32 {
	h := (^Button_State)(uintptr(win.GetWindowLongPtrW(container, win.GWLP_USERDATA)))
	button := win.HWND(h.control)
	size := button_ideal_size(button)
	if !button_painted(h) do return size
	dc := win.GetDC(button)
	defer win.ReleaseDC(button, dc)
	glyph, title, gap := button_content(h, dc, control_font(button))
	if h.button.kind == .Default do return {size.x + glyph + gap, size.y}
	if h.button.kind == .Icon do return {max(glyph + gap + title, 1), max(font_height(control_font(button)), button_icon_px(h))} // the content alone
	return {max(glyph + gap + title + 2 * px(BUTTON_PAD), px(64)), size.y}
}

// The same for a bare push button (the navigation bar's).
@(private)
button_ideal_size :: proc "contextless" (button: win.HWND) -> [2]i32 {
	ideal: win.SIZE
	win.Button_GetIdealSize(button, &ideal)
	return {max(ideal.cx + px(16), px(75)), font_height(control_font(button)) + px(8)}
}

// A painted button: the theme's push button (Default) or the kind's shape in the button's color
// with its state layer, then the glyph and the title; a disabled painted kind faded to 38% over
// the background.
@(private = "file")
button_draw :: proc(h: ^Button_State, kp: Key_Button_Paint, state: win.UINT) {
	rc := kp.rc
	if rc.right <= 0 || rc.bottom <= 0 do return
	mem := win.CreateCompatibleDC(kp.dc)
	defer win.DeleteDC(mem)
	bits: rawptr
	bmp := dib_section(rc.right, rc.bottom, &bits)
	defer win.DeleteObject(win.HGDIOBJ(bmp))
	old := win.SelectObject(mem, win.HGDIOBJ(bmp))
	defer win.SelectObject(mem, old)
	bg := background_brush_of(win.GetParent(kp.button))
	win.FillRect(mem, &rc, bg)

	b := &h.button
	pal := theme_palette()
	if in_light_dialog(kp.button) {
		accent := pal.accent
		pal = PALETTE_LIGHT
		pal.accent = accent
	}
	color := b.color.a > 0 ? b.color : pal.accent
	text := color
	disabled := h.disabled || state & win.CDIS_DISABLED != 0
	switch b.kind {
	case .Default:
		text = b.color.a > 0 ? b.color : (disabled ? pal.secondary_text : pal.text)
		part := PBS_NORMAL
		switch {
		case disabled:                          part = PBS_DISABLED
		case state & win.CDIS_SELECTED != 0:    part = PBS_PRESSED
		case state & win.CDIS_HOT != 0:         part = PBS_HOT
		case state & win.CDIS_FOCUS != 0:       part = PBS_DEFAULTED
		}
		if theme := win.GetWindowTheme(kp.button); theme != nil {
			DrawThemeBackground(theme, mem, BP_PUSHBUTTON, i32(part), &rc, nil)
		} else {
			win.FillRect(mem, &rc, g_theme_windows.surface)
		}
		if state & win.CDIS_FOCUS != 0 && state & win.CDIS_SHOWKEYBOARDCUES != 0 {
			focus := win.RECT{px(3), px(3), rc.right - px(3), rc.bottom - px(3)}
			DrawFocusRect(mem, &focus)
		}
	case .Icon: // its colour, else the style's, else the text colour; a round state layer
		text = b.color.a > 0 ? b.color : b.style.color.a > 0 ? b.style.color : pal.text
		if kp.ink > 0 {
			g: GpGraphics
			GdipCreateFromHDC(mem, &g)
			GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
			d := f32(min(rc.right, rc.bottom))
			brush := with_brush({text.r, text.g, text.b, kp.ink})
			GdipFillEllipse(g, brush, (f32(rc.right) - d) / 2 - 0.5, (f32(rc.bottom) - d) / 2 - 0.5, d, d)
			GdipDeleteBrush(brush)
			GdipDeleteGraphics(g)
		}
	case .Filled, .Text, .Outlined:
		if b.kind == .Filled do text = {1, 1, 1, 1}
		g: GpGraphics
		GdipCreateFromHDC(mem, &g)
		GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
		w, hh := f32(rc.right), f32(rc.bottom)
		r := f32(px(BUTTON_RADIUS))
		path := rounded_rect_path(-0.5, -0.5, w, hh, r) // pixel centres sit on whole coordinates
		layer := b.kind == .Filled ? Color{1, 1, 1, kp.ink} : Color{color.r, color.g, color.b, kp.ink}
		inks := [2]Color{b.kind == .Filled ? color : {}, layer}
		for c in inks do if c.a > 0 {
			brush := with_brush(c)
			GdipFillPath(g, brush, path)
			GdipDeleteBrush(brush)
		}
		GdipDeletePath(path)
		if b.kind == .Outlined {
			bw := f32(max(px(1), 1))
			pen := with_pen(color, f64(bw))
			frame := rounded_rect_path(bw / 2 - 0.5, bw / 2 - 0.5, w - bw, hh - bw, max(r - bw / 2, 0))
			GdipDrawPath(g, pen, frame)
			GdipDeletePath(frame)
			GdipDeletePen(pen)
		}
		GdipDeleteGraphics(g)
	}
	if b.style.color.a > 0 && b.kind != .Icon do text = b.style.color

	// The glyph and the title centred, the title cut with an ellipsis when the frame is too narrow.
	font := control_font(kp.button)
	glyph, title, gap := button_content(h, mem, font)
	pad := b.kind == .Default ? px(6) : b.kind == .Icon ? 0 : px(BUTTON_PAD) / 2
	x := max((rc.right - glyph - gap - title) / 2, pad)
	win.SetBkMode(mem, .TRANSPARENT)
	win.SetTextColor(mem, colorref(text))
	if glyph > 0 {
		icon := button_icon_font(font, button_icon_px(h))
		text_out(mem, icon, button_glyph(h), x, (rc.bottom - font_height(icon)) / 2)
		x += glyph + gap
	}
	if title > 0 {
		t := win.RECT{x, 0, max(rc.right - pad, x), rc.bottom}
		oldf := win.SelectObject(mem, win.HGDIOBJ(font))
		flags := u32(win.DrawTextFormat.DT_SINGLELINE) | u32(win.DrawTextFormat.DT_VCENTER) | u32(win.DrawTextFormat.DT_NOPREFIX) | u32(win.DrawTextFormat.DT_END_ELLIPSIS)
		win.DrawTextW(mem, wstr(b.title), -1, &t, win.DrawTextFormat(flags))
		win.SelectObject(mem, oldf)
	}

	if disabled && b.kind != .Default && bits != nil {
		GdiFlush()
		base := colorref_color(brush_colorref(bg))
		under := [3]f32{base.b, base.g, base.r} * 255
		pixels := ([^][4]u8)(bits)[:rc.right * rc.bottom]
		for &p in pixels do for i in 0 ..< 3 do p[i] = u8(under[i] + (f32(p[i]) - under[i]) * 0.38 + 0.5)
	}
	win.BitBlt(kp.dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
}

@(private)
button_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	h := (^Button_State)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
	if h == nil || h.control == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_SIZE:
		rc: win.RECT
		win.GetClientRect(hwnd, &rc)
		win.MoveWindow(win.HWND(h.control), 0, 0, rc.right, rc.bottom, true)
		return 0
	case win.WM_CTLCOLORBTN:
		return ctlcolor_button(lparam)
	case win.WM_ERASEBKGND: // the themed button asks its parent to paint its rounded corners
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_NOTIFY:
		if !button_painted(h) do break
		if kp, ok := key_button_paint(lparam); ok && kp.button == win.HWND(h.control) {
			button_draw(h, kp, (^win.NMCUSTOMDRAW)(uintptr(lparam)).uItemState)
			return win.CDRF_SKIPDEFAULT
		}
	case win.WM_COMMAND:
		if win.HWND(uintptr(lparam)) == win.HWND(h.control) && win.HIWORD(u32(wparam)) == win.BN_CLICKED {
			button_notify(h)
			return 0
		}
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}
