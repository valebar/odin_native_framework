#+build windows
#+private
package nv

// Windows scaffold backend. Win32 has no overlay, FAB or bottom tab bar, so the pieces are windows
// of their own: an "NVOverlay" holds its base and its other children, which the core places, above
// the base in add order (every child has WS_CLIPSIBLINGS, so the z-order is also the paint order);
// the scrim is the dialog's layered "NVScrim" with the overlay in GWLP_USERDATA, which reports a click; the FAB ("NVFab") and the tab
// bar ("NVTabbar") are painted with GDI+ (shapes) and GDI (the MDL2 glyphs and the text). The
// timer is SetTimer on the main window, whose WM_TIMER (app_windows.odin) fires it.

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
	wnd := win.CreateWindowExW(0, wstr(CLASS_OVERLAY), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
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
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

@(private)
_fab_init :: proc(h: ^Fab_Handle) {
	wnd := win.CreateWindowExW(0, wstr(CLASS_FAB), nil, win.WS_CHILD | win.WS_VISIBLE,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	h.root = View(wnd)
	h.control = rawptr(wnd)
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
	w := text_size(dc, g_windows.font, h.fab.title).cx + 2 * px(20)
	if glyph := fab_glyph(h); glyph != "" do w += text_size(dc, g_windows.icon_font, glyph).cx + px(8)
	return {max(w, size), size}
}

@(private)
fab_paint :: proc(hwnd: win.HWND, h: ^Fab_Handle) {
	ps: win.PAINTSTRUCT
	dc := win.BeginPaint(hwnd, &ps)
	defer win.EndPaint(hwnd, &ps)
	rc: win.RECT
	win.GetClientRect(hwnd, &rc)
	if rc.right <= 0 || rc.bottom <= 0 do return

	mem := win.CreateCompatibleDC(dc)
	defer win.DeleteDC(mem)
	bmp := dib_section(rc.right, rc.bottom)
	defer win.DeleteObject(win.HGDIOBJ(bmp))
	old := win.SelectObject(mem, win.HGDIOBJ(bmp))
	defer win.SelectObject(mem, old)
	win.FillRect(mem, &rc, background_brush_of(win.GetParent(hwnd))) // the corners: what the overlay erases with

	g: GpGraphics
	GdipCreateFromHDC(mem, &g)
	GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
	brush := with_brush(theme_palette().accent)
	w, hh := f32(rc.right), f32(rc.bottom)
	if h.fab.title == "" {
		GdipFillEllipse(g, brush, 0, 0, w - 1, hh - 1)
	} else {
		path := rounded_rect_path(0, 0, w - 1, hh - 1, hh / 2)
		GdipFillPath(g, brush, path)
		GdipDeletePath(path)
	}
	GdipDeleteBrush(brush)
	GdipDeleteGraphics(g)

	win.SetBkMode(mem, .TRANSPARENT)
	win.SetTextColor(mem, win.RGB(255, 255, 255))
	glyph := fab_glyph(h)
	gw, lw: i32
	if glyph != "" do gw = text_size(mem, g_windows.icon_font, glyph).cx
	if h.fab.title != "" do lw = text_size(mem, g_windows.font, h.fab.title).cx
	gap := glyph != "" && h.fab.title != "" ? px(8) : 0
	x := (rc.right - gw - gap - lw) / 2
	if glyph != "" {
		text_out(mem, g_windows.icon_font, glyph, x, (rc.bottom - font_height(g_windows.icon_font)) / 2)
		x += gw + gap
	}
	if h.fab.title != "" {
		text_out(mem, g_windows.font, h.fab.title, x, (rc.bottom - font_height(g_windows.font)) / 2)
	} else if glyph == "" {
		text_out(mem, g_windows.title, "+", (rc.right - text_size(mem, g_windows.title, "+").cx) / 2, (rc.bottom - font_height(g_windows.title)) / 2)
	}
	win.BitBlt(dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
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
	if h == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_PAINT:
		fab_paint(hwnd, h)
		return 0
	case win.WM_ERASEBKGND: // WM_PAINT covers every pixel
		return 1
	case win.WM_SIZE:
		// Cut to the painted shape (a circle, or a pill for the extended FAB), so a click in the
		// corners reaches what is under them; the system owns the region.
		w, hgt := i32(win.LOWORD(lparam)), i32(win.HIWORD(lparam))
		r := min(w, hgt)
		win.SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, w + 1, hgt + 1, r, r), true)
		return 0
	case win.WM_LBUTTONDOWN:
		win.SetCapture(hwnd)
		return 0
	case win.WM_LBUTTONUP:
		if win.GetCapture() != hwnd do return 0
		win.ReleaseCapture()
		rc: win.RECT
		win.GetClientRect(hwnd, &rc)
		x, y := win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)
		if x >= 0 && y >= 0 && x < rc.right && y < rc.bottom do fab_notify(h)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

@(private)
_tabbar_init :: proc(h: ^Tabbar_Handle) {
	wnd := win.CreateWindowExW(0, wstr(CLASS_TABBAR), nil, win.WS_CHILD | win.WS_VISIBLE,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	h.root = View(wnd)
	h.control = rawptr(wnd)
}

@(private)
_tabbar_select :: proc(h: ^Tabbar_Handle) {
	win.InvalidateRect(win.HWND(h.control), nil, false)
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

@(private)
tabbar_paint :: proc(hwnd: win.HWND, h: ^Tabbar_Handle) {
	ps: win.PAINTSTRUCT
	dc := win.BeginPaint(hwnd, &ps)
	defer win.EndPaint(hwnd, &ps)
	rc: win.RECT
	win.GetClientRect(hwnd, &rc)
	if rc.right <= 0 || rc.bottom <= 0 do return

	mem := win.CreateCompatibleDC(dc)
	defer win.DeleteDC(mem)
	bmp := dib_section(rc.right, rc.bottom)
	defer win.DeleteObject(win.HGDIOBJ(bmp))
	old := win.SelectObject(mem, win.HGDIOBJ(bmp))
	defer win.SelectObject(mem, old)
	pal := theme_palette()
	win.FillRect(mem, &rc, g_theme_windows.surface)
	line := win.CreateSolidBrush(colorref(pal.separator))
	top := win.RECT{0, 0, rc.right, 1}
	win.FillRect(mem, &top, line)
	win.DeleteObject(win.HGDIOBJ(line))

	win.SetBkMode(mem, .TRANSPARENT)
	n := i32(len(h.tabs))
	for t, i in h.tabs {
		x0, x1 := rc.right * i32(i) / n, rc.right * i32(i + 1) / n
		win.SetTextColor(mem, colorref(i == h.selected ? pal.accent : pal.secondary_text))
		y := px(6)
		if g_windows.icon_font != nil {
			if glyph := mdl2_glyphs[t.icon]; glyph != "" {
				gw := text_size(mem, g_windows.icon_font, glyph).cx
				text_out(mem, g_windows.icon_font, glyph, x0 + (x1 - x0 - gw) / 2, y)
			}
			y += font_height(g_windows.icon_font) + px(2)
		}
		tw := text_size(mem, g_windows.font, t.title).cx
		text_out(mem, g_windows.font, t.title, x0 + (x1 - x0 - tw) / 2, y)
	}
	win.BitBlt(dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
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
	case win.WM_PAINT:
		tabbar_paint(hwnd, h)
		return 0
	case win.WM_ERASEBKGND:
		return 1
	case win.WM_LBUTTONDOWN: // a tab is selected by a press and a release on the same cell
		g_tabbar_pressed = tabbar_cell(hwnd, h, lparam)
		if g_tabbar_pressed >= 0 do win.SetCapture(hwnd)
		return 0
	case win.WM_LBUTTONUP:
		if win.GetCapture() != hwnd do return 0
		win.ReleaseCapture()
		cell := tabbar_cell(hwnd, h, lparam)
		if cell < 0 || cell != g_tabbar_pressed do return 0
		tabbar_notify(h, cell) // sets h.selected
		win.InvalidateRect(hwnd, nil, false) // the window outlives a pop from on_tab until WM_NV_DESTROY
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// The cell pressed in the tab bar that holds the capture.
@(private) g_tabbar_pressed := -1

// The tab under the pointer, or -1 outside the bar.
@(private)
tabbar_cell :: proc "contextless" (hwnd: win.HWND, h: ^Tabbar_Handle, lparam: win.LPARAM) -> int {
	rc: win.RECT
	win.GetClientRect(hwnd, &rc)
	x, y := win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)
	if rc.right <= 0 || x < 0 || y < 0 || x >= rc.right || y >= rc.bottom || len(h.tabs) == 0 do return -1
	return int(x * i32(len(h.tabs)) / rc.right)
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
			if win.IsWindow(d.canvas) do win.InvalidateRect(d.canvas, nil, false)
		} else {
			timer_fire_id(d.id)
		}
	}
	hires_arm()
}
