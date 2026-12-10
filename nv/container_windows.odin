#+build windows
#+private
package nv

// Windows container backend: an "NVContainer" window that is the border box, its child placed by
// the core; it paints itself with GDI+ (a rounded rect over the parent's background) into an
// off-screen bitmap. Its fill is also a GDI brush (Container_State.box) that background_brush_of
// hands to every window inside it.

import win "core:sys/windows"

@(private)
_container_init :: proc(h: ^Container_State) {
	wnd := win.CreateWindowExW(win.WS_EX_CONTROLPARENT, wstr(CLASS_CONTAINER), nil, win.WS_CHILD | win.WS_VISIBLE | win.WS_CLIPCHILDREN,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	h.root = View(wnd)
	container_make_brush(h)
	if h.container.child != nil do win.SetParent(win.HWND(h.container.child), wnd)
}

// The size is the core's.
@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if .Color in parts {
		container_make_brush(h)
		// Every window inside erases with the new brush.
		win.RedrawWindow(win.HWND(h.root), nil, nil, win.RedrawWindowFlags(u32(win.RedrawWindowFlags.RDW_INVALIDATE) | u32(win.RedrawWindowFlags.RDW_ERASE) | u32(win.RedrawWindowFlags.RDW_ALLCHILDREN)))
	}
}

// (Re)creates the solid brush of the fill; nil without a color.
@(private)
container_make_brush :: proc "contextless" (h: ^Container_State) {
	if h.box != nil do win.DeleteObject(win.HGDIOBJ(h.box))
	h.box = nil
	if h.container.color.a <= 0 do return
	c := color_argb(h.container.color)
	h.box = rawptr(win.CreateSolidBrush(win.RGB(c >> 16 & 0xff, c >> 8 & 0xff, c & 0xff)))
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
	x, y := f32(0), f32(0)
	w, hh := f32(rc.right), f32(rc.bottom)
	if w > 0 && hh > 0 && (c.color.a > 0 || c.border_width > 0) {
		g: GpGraphics
		GdipCreateFromHDC(mem, &g) // in px: no world transform
		GdipSetSmoothingMode(g, GP_SMOOTHING_ANTIALIAS)
		r := f32(px(c.radius))
		if c.color.a > 0 {
			brush := with_brush(c.color)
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
	case win.WM_NCDESTROY: // a popped page is destroyed with its children
		if h.box != nil do win.DeleteObject(win.HGDIOBJ(h.box))
		h.box = nil
		return 0
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

