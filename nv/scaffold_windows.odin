#+build windows
#+private
package nv

// Windows scaffold backend. Win32 has no overlay, FAB or bottom tab bar, so the pieces are windows
// of their own: an "NVOverlay" holds its base and its other children, which the core places, above
// the base in add order (every child has WS_CLIPSIBLINGS, so the z-order is also the paint order);
// the scrim is the dialog's layered "NVScrim" with the overlay in GWLP_USERDATA, which reports a click; the FAB ("NVFab") and the tab
// bar ("NVTabbar") hold custom-drawn push buttons (focus, keys, an accessible name and role),
// painted with GDI+ (shapes) and GDI (the MDL2 glyphs and the text). The
// timer is SetTimer on the main window, whose WM_TIMER (app_windows.odin) fires it.

import "core:fmt"
import "core:log"
import "core:strings"
import "core:time"
import win "core:sys/windows"

@(private) CLASS_OVERLAY :: "NVOverlay"
@(private) CLASS_FAB     :: "NVFab"
@(private) CLASS_TABBAR  :: "NVTabbar"

@(private) FAB_SIZE :: 56.0 // dp

// The core lays out again (a hidden child takes no space).
@(private)
_view_set_hidden :: proc(v: View, hidden: bool) {
	win.ShowWindow(win.HWND(v), hidden ? win.SW_HIDE : win.SW_SHOW)
}

// EnableWindow disables the children too, and a disabled window takes neither clicks nor the focus.
@(private)
_view_set_enabled :: proc(v: View, enabled: bool) {
	hwnd := win.HWND(v)
	if !enabled && win.IsChild(hwnd, win.GetFocus()) do win.SetFocus(g_windows.parking)
	win.EnableWindow(hwnd, win.BOOL(enabled))
}

@(private)
window_add_style :: proc "contextless" (hwnd: win.HWND, style: win.DWORD) {
	win.SetWindowLongPtrW(hwnd, win.GWL_STYLE, win.GetWindowLongPtrW(hwnd, win.GWL_STYLE) | win.LONG_PTR(style))
}

@(private)
_overlay_init :: proc(h: ^Overlay_Handle) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_OVERLAY), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	base := win.HWND(h.base)
	window_add_style(base, win.WS_CLIPSIBLINGS)
	win.SetParent(base, wnd)
	h.root = View(wnd)
}

// The core places the children; `add` puts one on top (SetParent puts it above its new siblings).
@(private)
_overlay_place :: proc(h: ^Overlay_Handle, child: View, _: Overlay_Place, add: bool) {
	if !add do return
	hwnd := win.HWND(child)
	window_add_style(hwnd, win.WS_CLIPSIBLINGS)
	win.SetParent(hwnd, win.HWND(h.root))
	win.SetWindowPos(hwnd, nil, 0, 0, 0, 0, win.SWP_NOMOVE | win.SWP_NOSIZE | win.SWP_NOACTIVATE) // HWND_TOP
}

@(private)
_overlay_scrim_init :: proc(h: ^Overlay_Handle) {
	scrim := win.CreateWindowExW(win.WS_EX_LAYERED, wstr(CLASS_SCRIM), nil,
		win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPSIBLINGS, 0, 0, 0, 0, win.HWND(h.root), nil, g_windows.hinstance, nil)
	if scrim == nil { // the drawer then opens without one (scaffold_create skips a nil scrim)
		log.warnf("nv: the drawer's scrim was not created (error %d); a layered child window needs the app manifest's Windows 10 supportedOS", win.GetLastError())
		return
	}
	win.SetLayeredWindowAttributes(scrim, 0, SCRIM_ALPHA, win.LWA_ALPHA)
	win.SetWindowLongPtrW(scrim, win.GWLP_USERDATA, win.LONG_PTR(uintptr(h))) // scrim_proc reports the click
	win.SetWindowPos(scrim, nil, 0, 0, 0, 0, win.SWP_NOMOVE | win.SWP_NOSIZE | win.SWP_NOACTIVATE) // a new child starts at the bottom
	h.scrim = View(scrim) // the core makes it fill the overlay
}

@(private)
overlay_handle_of :: proc "contextless" (hwnd: win.HWND) -> ^Overlay_Handle {
	return (^Overlay_Handle)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
}

@(private)
overlay_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	h := overlay_handle_of(hwnd)
	if h == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_CTLCOLORSTATIC: // a bare label as the base
		return ctlcolor_static(wparam, lparam)
	case win.WM_CTLCOLORBTN:
		return ctlcolor_button(lparam)
	case win.WM_ERASEBKGND:
		return erase_background(hwnd, win.HDC(wparam))
	case win.WM_NCHITTEST: // a Stack in a tap row: the row's, as a Row / Column is
		if in_tap_row(hwnd) do return win.HTTRANSPARENT
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

@(private)
_fab_init :: proc(h: ^Fab_Handle) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_FAB), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	h.root = View(wnd)
	h.control = rawptr(key_button(wnd, h.fab.title != "" ? h.fab.title : icon_name(h.fab.icon), 0))
}

// A push button in `parent`, which paints it (NM_CUSTOMDRAW, key_button_paint) and gets its
// BN_CLICKED; focusable, `title` its accessible name. Not BS_OWNERDRAW, which has no hover state.
// Enter clicks it through the dialog manager.
@(private)
key_button :: proc(parent: win.HWND, title: string, id: int) -> win.HWND {
	b := win.CreateWindowExW(0, wstr("Button"), wstr(title), win.WS_CHILD | win.WS_VISIBLE | win.WS_TABSTOP | win.BS_PUSHBUTTON,
		0, 0, 0, 0, parent, win.HMENU(uintptr(id)), g_windows.hinstance, nil)
	win.SetWindowSubclass(b, key_button_subclass, 0, 0)
	return b
}

// The focus a click took from another control, given back after the click (as the FAB and tabs
// elsewhere, a click doesn't move the focus). A button cancels its press when it loses the focus.
@(private) g_key_button_prev: win.HWND

// Left / Right move the focus to the previous / next sibling (the tab bar's cells) and show the
// keyboard cues, as the dialog manager's arrows would.
@(private)
key_button_subclass :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM, id: win.UINT_PTR, _: win.DWORD_PTR) -> win.LRESULT {
	switch msg {
	case win.WM_NCDESTROY:
		RemoveWindowSubclass(hwnd, key_button_subclass, id)
	case win.WM_LBUTTONDOWN:
		if f := win.GetFocus(); f != hwnd do g_key_button_prev = f
	case win.WM_LBUTTONUP:
		r := win.DefSubclassProc(hwnd, msg, wparam, lparam) // BN_CLICKED
		prev := g_key_button_prev
		g_key_button_prev = nil
		if prev != nil && win.GetFocus() == hwnd && win.IsWindow(prev) && win.IsWindowEnabled(prev) && win.IsWindowVisible(prev) do win.SetFocus(prev)
		return r
	case win.WM_GETDLGCODE:
		return win.DefSubclassProc(hwnd, msg, wparam, lparam) | DLGC_WANTARROWS
	case win.WM_KEYDOWN:
		if wparam != win.VK_LEFT && wparam != win.VK_RIGHT do break
		if next := win.GetWindow(hwnd, wparam == win.VK_LEFT ? win.GW_HWNDPREV : win.GW_HWNDNEXT); next != nil {
			win.SendMessageW(g_windows.parking, win.WM_CHANGEUISTATE, win.WPARAM(UIS_CLEAR | UISF_HIDEFOCUS << 16), 0)
			win.SetFocus(next)
		}
		return 0
	}
	return win.DefSubclassProc(hwnd, msg, wparam, lparam)
}

// An icon's name for a button without a title ("Person_Add" → "Person Add").
@(private)
icon_name :: proc(icon: Icon) -> string {
	n, _ := strings.replace_all(fmt.tprint(icon), "_", " ", context.temp_allocator)
	return n
}

@(private)
fab_handle_of :: proc "contextless" (hwnd: win.HWND) -> ^Fab_Handle {
	return (^Fab_Handle)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
}

// The glyph, unless there is no icon font or no glyph for the icon.
@(private)
fab_glyph :: proc "contextless" (h: ^Fab_Handle) -> string {
	return g_windows.icon_font != nil ? mdl2_glyphs[h.fab.icon] : ""
}

// Natural size in px: a 56dp circle, or 56dp high around the glyph and the title (extended).
@(private)
fab_measure :: proc(hwnd: win.HWND) -> [2]i32 {
	h := fab_handle_of(hwnd)
	size := px(FAB_SIZE)
	if h == nil || h.fab.title == "" do return {size, size}
	dc := win.GetDC(hwnd)
	defer win.ReleaseDC(hwnd, dc)
	w := gdi_text_size(dc, g_windows.font, h.fab.title).cx + 2 * px(20)
	if glyph := fab_glyph(h); glyph != "" do w += gdi_text_size(dc, g_windows.icon_font, glyph).cx + px(8)
	return {max(w, size), size}
}

// What a key_button's parent paints: its whole client rect (from 0, 0), and the state layer's
// opacity (Material's hover, keyboard focus and pressed).
@(private)
Key_Button_Paint :: struct {
	button: win.HWND,
	dc:     win.HDC,
	rc:     win.RECT,
	id:     int,
	ink:    f32,
}

// A parent's WM_NOTIFY: true with the paint for a key_button's NM_CUSTOMDRAW prepaint, which the
// parent answers with CDRF_SKIPDEFAULT once it painted (other stages: DefWindowProc).
@(private)
key_button_paint :: proc "contextless" (lparam: win.LPARAM) -> (Key_Button_Paint, bool) {
	cd := (^win.NMCUSTOMDRAW)(uintptr(lparam))
	if cd.hdr.code != NM_CUSTOMDRAW || cd.dwDrawStage != win.CDDS_PREPAINT do return {}, false
	ink: f32
	switch {
	case cd.uItemState & win.CDIS_SELECTED != 0:                                          ink = 0.16
	case cd.uItemState & win.CDIS_FOCUS != 0 && cd.uItemState & win.CDIS_SHOWKEYBOARDCUES != 0: ink = 0.12
	case cd.uItemState & win.CDIS_HOT != 0:                                               ink = 0.08
	}
	return {cd.hdr.hwndFrom, cd.hdc, cd.rc, int(cd.hdr.idFrom), ink}, true
}

// The shape in the accent with its state layer, then the glyph and the title in white.
@(private)
fab_draw :: proc(h: ^Fab_Handle, kp: Key_Button_Paint) {
	rc := kp.rc
	if rc.right <= 0 || rc.bottom <= 0 do return
	mem := win.CreateCompatibleDC(kp.dc)
	defer win.DeleteDC(mem)
	bmp := dib_section(rc.right, rc.bottom)
	defer win.DeleteObject(win.HGDIOBJ(bmp))
	old := win.SelectObject(mem, win.HGDIOBJ(bmp))
	defer win.SelectObject(mem, old)
	win.FillRect(mem, &rc, background_brush_of(win.GetParent(win.GetParent(kp.button)))) // the corners: what the overlay erases with

	g: GpGraphics
	GdipCreateFromHDC(mem, &g)
	GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
	w, hh := f32(rc.right), f32(rc.bottom)
	path: GpPath
	if h.fab.title != "" do path = rounded_rect_path(0, 0, w - 1, hh - 1, hh / 2)
	inks := [2]Color{theme_palette().accent, {1, 1, 1, kp.ink}}
	for c in inks do if c.a > 0 {
		brush := with_brush(c)
		if path == nil {
			GdipFillEllipse(g, brush, 0, 0, w - 1, hh - 1)
		} else {
			GdipFillPath(g, brush, path)
		}
		GdipDeleteBrush(brush)
	}
	if path != nil do GdipDeletePath(path)
	GdipDeleteGraphics(g)

	win.SetBkMode(mem, .TRANSPARENT)
	win.SetTextColor(mem, win.RGB(255, 255, 255))
	glyph := fab_glyph(h)
	gw, lw: i32
	if glyph != "" do gw = gdi_text_size(mem, g_windows.icon_font, glyph).cx
	if h.fab.title != "" do lw = gdi_text_size(mem, g_windows.font, h.fab.title).cx
	gap := glyph != "" && h.fab.title != "" ? px(8) : 0
	x := (rc.right - gw - gap - lw) / 2
	if glyph != "" {
		text_out(mem, g_windows.icon_font, glyph, x, (rc.bottom - font_height(g_windows.icon_font)) / 2)
		x += gw + gap
	}
	if h.fab.title != "" {
		text_out(mem, g_windows.font, h.fab.title, x, (rc.bottom - font_height(g_windows.font)) / 2)
	} else if glyph == "" {
		text_out(mem, g_windows.title, "+", (rc.right - gdi_text_size(mem, g_windows.title, "+").cx) / 2, (rc.bottom - font_height(g_windows.title)) / 2)
	}
	win.BitBlt(kp.dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
}

@(private)
text_out :: proc(dc: win.HDC, font: win.HFONT, text: string, x, y: i32) {
	w := wstr(text)
	old := win.SelectObject(dc, win.HGDIOBJ(font))
	win.TextOutW(dc, x, y, w, i32(len(string16_of(w))))
	win.SelectObject(dc, old)
}

@(private)
fab_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	h := fab_handle_of(hwnd)
	if h == nil || h.control == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_ERASEBKGND: // the button covers every pixel
		return 1
	case win.WM_SIZE:
		// Cut to the painted shape (a circle, or a pill for the extended FAB), so a click in the
		// corners reaches what is under them; the system owns the region.
		w, hgt := i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam))
		r := min(w, hgt)
		win.SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, w + 1, hgt + 1, r, r), true)
		win.MoveWindow(win.HWND(h.control), 0, 0, w, hgt, true)
		return 0
	case win.WM_NOTIFY:
		if kp, ok := key_button_paint(lparam); ok {
			fab_draw(h, kp)
			return win.CDRF_SKIPDEFAULT
		}
	case win.WM_COMMAND:
		if win.HWND(uintptr(lparam)) == win.HWND(h.control) && win.HIWORD(u32(wparam)) == win.BN_CLICKED {
			fab_notify(h)
			return 0
		}
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// The tab bar: one key_button per tab (its control id the index) in an "NVTabbar", which
// lays them out side by side and paints them.
@(private)
_tabbar_init :: proc(h: ^Tabbar_Handle) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_TABBAR), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	for t, i in h.tabs do key_button(wnd, t.title, i)
	h.root = View(wnd)
	h.control = rawptr(wnd)
}

@(private)
_tabbar_select :: proc(h: ^Tabbar_Handle) {
	win.RedrawWindow(win.HWND(h.control), nil, nil, .RDW_INVALIDATE | .RDW_ALLCHILDREN)
}

@(private)
tabbar_handle_of :: proc "contextless" (hwnd: win.HWND) -> ^Tabbar_Handle {
	return (^Tabbar_Handle)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
}

// Natural height in px: the glyph line (when there is an icon font), the title line and padding;
// the width stretches.
@(private)
tabbar_measure :: proc "contextless" (_: win.HWND) -> [2]i32 {
	hgt := px(6) + font_height(g_windows.font) + px(6)
	if g_windows.icon_font != nil do hgt += font_height(g_windows.icon_font) + px(2)
	return {0, hgt}
}

// A cell: the bar's surface with its top separator, the state layer, then the glyph and the title,
// in the accent when selected.
@(private)
tabbar_draw :: proc(h: ^Tabbar_Handle, kp: Key_Button_Paint) {
	i := kp.id
	rc := kp.rc
	if i >= len(h.tabs) || rc.right <= 0 || rc.bottom <= 0 do return
	mem := win.CreateCompatibleDC(kp.dc)
	defer win.DeleteDC(mem)
	bmp := dib_section(rc.right, rc.bottom)
	defer win.DeleteObject(win.HGDIOBJ(bmp))
	old := win.SelectObject(mem, win.HGDIOBJ(bmp))
	defer win.SelectObject(mem, old)
	pal := theme_palette()
	win.FillRect(mem, &rc, g_theme_windows.surface)
	if kp.ink > 0 {
		c := pal.text
		c.a = kp.ink
		g: GpGraphics
		GdipCreateFromHDC(mem, &g)
		brush := with_brush(c)
		GdipFillRectangle(g, brush, 0, 0, f32(rc.right), f32(rc.bottom))
		GdipDeleteBrush(brush)
		GdipDeleteGraphics(g)
	}
	line := win.CreateSolidBrush(colorref(pal.separator))
	top := win.RECT{0, 0, rc.right, 1}
	win.FillRect(mem, &top, line)
	win.DeleteObject(win.HGDIOBJ(line))

	t := h.tabs[i]
	win.SetBkMode(mem, .TRANSPARENT)
	win.SetTextColor(mem, colorref(i == h.selected ? pal.accent : pal.secondary_text))
	y := px(6)
	if g_windows.icon_font != nil {
		if glyph := mdl2_glyphs[t.icon]; glyph != "" {
			gw := gdi_text_size(mem, g_windows.icon_font, glyph).cx
			text_out(mem, g_windows.icon_font, glyph, (rc.right - gw) / 2, y)
		}
		y += font_height(g_windows.icon_font) + px(2)
	}
	tw := gdi_text_size(mem, g_windows.font, t.title).cx
	text_out(mem, g_windows.font, t.title, (rc.right - tw) / 2, y)
	win.BitBlt(kp.dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
}

@(private)
tabbar_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	h := tabbar_handle_of(hwnd)
	if h == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_ERASEBKGND: // the cells cover every pixel
		return 1
	case win.WM_SIZE:
		w, hgt := i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam))
		n := i32(len(h.tabs))
		for i in 0 ..< n {
			x0, x1 := w * i / n, w * (i + 1) / n
			win.MoveWindow(win.GetDlgItem(hwnd, i), x0, 0, x1 - x0, hgt, true)
		}
		return 0
	case win.WM_NOTIFY:
		if kp, ok := key_button_paint(lparam); ok {
			tabbar_draw(h, kp)
			return win.CDRF_SKIPDEFAULT
		}
	case win.WM_COMMAND:
		if win.HIWORD(u32(wparam)) != win.BN_CLICKED do break
		tabbar_notify(h, int(win.LOWORD(u32(wparam)))) // sets h.selected; ignores the one shown
		// the window outlives a pop from on_tab until WM_NV_DESTROY
		win.RedrawWindow(hwnd, nil, nil, .RDW_INVALIDATE | .RDW_ALLCHILDREN)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

@(private) WM_NV_POSTED :: win.WM_APP + 3 // lparam: the ^Timer (post_main)

// PostMessageW is thread-safe; window_proc fires the timer.
@(private)
_post_timer :: proc(t: ^Timer) {
	win.PostMessageW(g_windows.parking, WM_NV_POSTED, 0, win.LPARAM(uintptr(t)))
}

// A timer is SetTimer on the main window (window_proc's WM_TIMER) under an id never reused, so a
// WM_TIMER still queued after a KillTimer finds nothing. SetTimer fires on the system tick (about
// 16 ms, and timeBeginPeriod does not change it), so an 18 ms timer took 33 and animations ran at
// 30 fps: a short one also waits on a high-resolution waitable timer in the message loop
// (app_windows.odin). The SetTimer stays for modal loops (a window drag), which don't run ours;
// whichever comes first fires the timer and cancels the other.
@(private)
_post_delayed :: proc(ms: int, t: ^Timer) {
	if g_timers.pending == nil do g_timers.pending = make(map[uintptr]^Timer, nv_heap())
	g_timers.next += 1
	id := g_timers.next
	g_timers.pending[id] = t
	win.SetTimer(g_windows.parking, id, win.UINT(max(ms, 1)), nil)
	if ms < HIRES_SHORT do hires_add(ms, {id = id})
}

@(private) HIRES_SHORT :: 32 // ms: a timer under two ticks

// A short timer's or a canvas's next frame (canvas_windows.odin), when it is due.
@(private) Hires_Due :: struct {
	at:     time.Tick,
	id:     uintptr,  // a pending timer's
	canvas: win.HWND, // or a canvas to invalidate
}

@(private) g_timers: struct {
	next:    uintptr,
	pending: map[uintptr]^Timer,
	hires:   win.HANDLE, // nil before Windows 10 1803: SetTimer alone
	due:     [dynamic]Hires_Due,
}

@(private)
timers_start :: proc() {
	g_timers.hires = win.CreateWaitableTimerExW(nil, nil, win.CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, win.TIMER_ALL_ACCESS)
	g_timers.due = make([dynamic]Hires_Due, nv_heap())
}

// The pending timer `id` fires (its SetTimer or its waitable time came).
@(private)
timer_fire_id :: proc(id: uintptr) {
	t, ok := g_timers.pending[id]
	if !ok do return
	delete_key(&g_timers.pending, id)
	win.KillTimer(g_windows.parking, id)
	for d, i in g_timers.due do if d.id == id {
		ordered_remove(&g_timers.due, i)
		break
	}
	timer_fire(t)
}

@(private)
hires_add :: proc(ms: int, d: Hires_Due) {
	if g_timers.hires == nil do return
	d := d
	d.at = time.tick_add(time.tick_now(), time.Duration(ms) * time.Millisecond)
	append(&g_timers.due, d)
	hires_arm()
}

// A canvas's frame timer fired by SetTimer, or the canvas went.
@(private)
hires_drop_canvas :: proc(hwnd: win.HWND) {
	#reverse for d, i in g_timers.due do if d.canvas == hwnd do ordered_remove(&g_timers.due, i)
}

// The waitable timer at the earliest due.
@(private)
hires_arm :: proc() {
	if len(g_timers.due) == 0 do return
	first := g_timers.due[0].at
	for d in g_timers.due do if time.tick_diff(d.at, first) > 0 do first = d.at
	wait := max(time.tick_diff(time.tick_now(), first), 0)
	due := win.LARGE_INTEGER(-max(i64(wait) / 100, 1)) // relative, in 100 ns
	win.SetWaitableTimerEx(g_timers.hires, &due, 0, nil, nil, nil, 0)
}

// The message loop's wait: true while a short timer is queued on the waitable timer.
@(private)
hires_waiting :: proc() -> bool {
	return g_timers.hires != nil && len(g_timers.due) > 0
}

// The waitable timer signalled: what is due (within a millisecond) fires, the rest waits again.
@(private)
hires_fire :: proc() {
	limit := time.tick_add(time.tick_now(), time.Millisecond)
	ready := make([dynamic]Hires_Due, context.temp_allocator)
	#reverse for d, i in g_timers.due do if time.tick_diff(d.at, limit) >= 0 {
		append(&ready, d)
		ordered_remove(&g_timers.due, i)
	}
	#reverse for d in ready {
		if d.canvas != nil {
			win.KillTimer(d.canvas, CANVAS_FRAME_TIMER)
			if !win.IsWindow(d.canvas) do continue
			if h := (^Canvas_State)(uintptr(win.GetWindowLongPtrW(d.canvas, win.GWLP_USERDATA))); h != nil do canvas_invalidate(d.canvas, h)
		} else {
			timer_fire_id(d.id)
		}
	}
	hires_arm()
}
