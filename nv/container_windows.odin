#+build windows
#+private
package nv

// Windows container backend: an "NVContainer" window that is the border box, its child placed by
// the core; it paints itself with GDI+ (a rounded rect over the parent's background) into an
// off-screen bitmap. Its fill is also a GDI brush (Container_State.box, made by container_brush)
// that background_brush_of hands to every window inside it. A tap row (on_tap) captures the mouse
// on a press and is pressed while the mouse is inside; a release inside taps. A label inside lets
// the click through (a Static answers HTTRANSPARENT), and so do a Row / Column, a plain Container and
// an image inside one (in_tap_row); a button keeps its own.

import win "core:sys/windows"

@(private)
_container_init :: proc(h: ^Container_State) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_CONTAINER), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	h.root = View(wnd)
	if h.container.child != nil do win.SetParent(win.HWND(h.container.child), wnd)
}

// The size is the core's.
@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if parts & {.Color, .Pressed} != {} {
		container_drop_brush(h)
		// Every window inside erases with the new brush.
		win.RedrawWindow(win.HWND(h.root), nil, nil, win.RedrawWindowFlags(u32(win.RedrawWindowFlags.RDW_INVALIDATE) | u32(win.RedrawWindowFlags.RDW_ERASE) | u32(win.RedrawWindowFlags.RDW_ALLCHILDREN)))
	}
}

@(private)
container_drop_brush :: proc "contextless" (h: ^Container_State) {
	if h.box != nil do win.DeleteObject(win.HGDIOBJ(h.box))
	h.box = nil
}

// The fill as a solid brush: a translucent one blended over what is behind the container, as
// container_paint draws it. Remade when that blend changes (a theme switch, a new parent).
@(private)
container_brush :: proc "contextless" (hwnd: win.HWND, h: ^Container_State) -> win.HBRUSH {
	context = h.ctx
	c := container_fill(h)
	want := colorref(c)
	if c.a < 1 do want = blend_colorref(c, brush_colorref(background_brush_of(win.GetParent(hwnd))))
	if h.box != nil && brush_colorref(win.HBRUSH(h.box)) == want do return win.HBRUSH(h.box)
	container_drop_brush(h)
	h.box = rawptr(win.CreateSolidBrush(want))
	return win.HBRUSH(h.box)
}

// `c` over the opaque `under`, in 8-bit alpha like GDI+.
@(private)
blend_colorref :: proc "contextless" (c: Color, under: win.COLORREF) -> win.COLORREF {
	a := u32(clamp(c.a, 0, 1) * 255 + 0.5)
	src, dst := u32(colorref(c)), u32(under)
	out: u32
	for shift in ([3]u32{0, 8, 16}) {
		v := ((src >> shift & 0xff) * a + (dst >> shift & 0xff) * (255 - a) + 127) / 255
		out |= v << shift
	}
	return win.COLORREF(out)
}

@(private)
container_handle_of :: proc "contextless" (hwnd: win.HWND) -> ^Container_State {
	return (^Container_State)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
}

// A rounded rectangle as a GDI+ path (four quarter arcs); the caller deletes it.
@(private)
rounded_rect_path :: proc "contextless" (x, y, w, h, r: f32) -> GpPath {
	path: GpPath
	GdipCreatePath(0, &path) // FillModeAlternate
	d := min(2 * r, w, h)
	GdipAddPathArc(path, x, y, d, d, 180, 90)
	GdipAddPathArc(path, x + w - d, y, d, d, 270, 90)
	GdipAddPathArc(path, x + w - d, y + h - d, d, d, 0, 90)
	GdipAddPathArc(path, x, y + h - d, d, d, 90, 90)
	GdipClosePathFigure(path)
	return path
}

@(private)
container_paint :: proc(hwnd: win.HWND, h: ^Container_State) {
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
	win.FillRect(mem, &rc, background_brush_of(win.GetParent(hwnd))) // the rounded corners show the parent

	c := &h.container
	fill := container_fill(h)
	x, y := f32(0), f32(0)
	w, hh := f32(rc.right), f32(rc.bottom)
	if w > 0 && hh > 0 && (fill.a > 0 || c.border_width > 0) {
		g: GpGraphics
		GdipCreateFromHDC(mem, &g) // in px: no world transform
		GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
		r := f32(px(c.radius))
		if fill.a > 0 {
			brush := with_brush(fill)
			if r > 0 {
				path := rounded_rect_path(x, y, w, hh, r)
				GdipFillPath(g, brush, path)
				GdipDeletePath(path)
			} else {
				GdipFillRectangle(g, brush, x, y, w, hh)
			}
			GdipDeleteBrush(brush)
		}
		if c.border_width > 0 {
			bw := f32(px(c.border_width))
			pen := with_pen(c.border_color, f64(bw))
			// The stroke is centered on the path, so the path is inset by half the width to keep it inside.
			ix, iy, iw, ih := x + bw / 2, y + bw / 2, w - bw, hh - bw
			if r > 0 {
				path := rounded_rect_path(ix, iy, iw, ih, max(r - bw / 2, 0))
				GdipDrawPath(g, pen, path)
				GdipDeletePath(path)
			} else {
				GdipDrawRectangle(g, pen, ix, iy, iw, ih)
			}
			GdipDeletePen(pen)
		}
		GdipDeleteGraphics(g)
	}

	win.BitBlt(dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
}

@(private)
container_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	h := container_handle_of(hwnd)
	if h == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_SIZE:
		win.InvalidateRect(hwnd, nil, false)
		return 0
	case win.WM_PAINT:
		container_paint(hwnd, h)
		return 0
	case win.WM_ERASEBKGND:
		return 1 // WM_PAINT covers every pixel
	case win.WM_CTLCOLORSTATIC:
		return ctlcolor_static(wparam, lparam)
	case win.WM_NCHITTEST:
		if h.container.on_tap == nil && in_tap_row(hwnd) do return win.HTTRANSPARENT
	case win.WM_LBUTTONDOWN:
		if h.container.on_tap == nil do break
		win.SetCapture(hwnd)
		container_press_notify(h, true)
		return 0
	case win.WM_MOUSEMOVE:
		if win.GetCapture() == hwnd do container_press_notify(h, container_inside(hwnd, lparam))
		return 0
	case win.WM_LBUTTONUP:
		if win.GetCapture() != hwnd do break
		tap := h.pressed && container_inside(hwnd, lparam)
		win.ReleaseCapture() // WM_CAPTURECHANGED releases the press
		if tap do container_tap_notify(h)
		return 0
	case win.WM_CAPTURECHANGED:
		container_press_notify(h, false)
		return 0
	case win.WM_NCDESTROY: // a popped page is destroyed with its children
		container_drop_brush(h)
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}


@(private = "file")
container_inside :: proc "contextless" (hwnd: win.HWND, lparam: win.LPARAM) -> bool {
	rc: win.RECT
	win.GetClientRect(hwnd, &rc)
	x, y := win.GET_X_LPARAM(lparam), win.GET_Y_LPARAM(lparam)
	return x >= 0 && y >= 0 && x < rc.right && y < rc.bottom
}

// Whether a tap row holds the window: then a window that only holds or shows others lets the
// click through to it.
@(private)
in_tap_row :: proc "contextless" (hwnd: win.HWND) -> bool {
	for p := win.GetParent(hwnd); p != nil; p = win.GetParent(p) {
		if !class_is(p, CLASS_CONTAINER) do continue
		if h := container_handle_of(p); h != nil && h.container.on_tap != nil do return true
	}
	return false
}
