#+build windows
#+private
package nv

// Windows automation (automation.odin): the main window's client area in points (the NVNav
// host's bar is part of it), child windows found as a click would find them, the bar's buttons
// (nav_windows.odin) as the bar, PrintWindow's picture saved as PNG by GDI+.

import "base:runtime"
import "core:strings"
import win "core:sys/windows"

PW_CLIENTONLY        :: 0x1
PW_RENDERFULLCONTENT :: 0x2
GA_ROOT              :: 2

// GDI+'s PNG encoder: {557CF406-1A04-11D3-9A73-0000F81EF32E}.
PNG_ENCODER := win.GUID{0x557CF406, 0x1A04, 0x11D3, {0x9A, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E}}

_auto_window :: proc() -> [4]f64 {
	rc: win.RECT
	if g_windows.parking == nil || !win.GetClientRect(g_windows.parking, &rc) do return {}
	return {0, 0, dp(rc.right - rc.left), dp(rc.bottom - rc.top)}
}

_auto_rect :: proc(v: View) -> ([4]f64, bool) {
	hwnd := win.HWND(v)
	if hwnd == nil || g_windows.parking == nil || GetAncestor(hwnd, GA_ROOT) != g_windows.parking do return {}, false
	if !win.IsWindowVisible(hwnd) do return {}, false
	rc: win.RECT
	win.GetClientRect(hwnd, &rc)
	pts := [2]win.POINT{{rc.left, rc.top}, {rc.right, rc.bottom}}
	MapWindowPoints(hwnd, g_windows.parking, &pts[0], 2)
	return {dp(pts[0].x), dp(pts[0].y), dp(pts[1].x - pts[0].x), dp(pts[1].y - pts[0].y)}, true
}

// With `click`, the window a click reaches: a Static label answers WM_NCHITTEST with
// HTTRANSPARENT and the click goes to what is under it. Without, the topmost window drawn there.
_auto_hit :: proc(x, y: f64, click: bool) -> View {
	if g_windows.parking == nil do return nil
	pt := win.POINT{px(x), px(y)}
	win.ClientToScreen(g_windows.parking, &pt)
	hit: win.HWND
	for c := auto_child_at(g_windows.parking, pt, click); c != nil; c = auto_child_at(c, pt, click) do hit = c
	return View(hit)
}

// The child under a screen point, from the top of the Z order down.
auto_child_at :: proc(parent: win.HWND, pt: win.POINT, click: bool) -> win.HWND {
	for c := win.GetWindow(parent, win.GW_CHILD); c != nil; c = win.GetWindow(c, win.GW_HWNDNEXT) {
		rc: win.RECT
		if !win.IsWindowVisible(c) || !win.GetWindowRect(c, &rc) do continue
		if pt.x < rc.left || pt.x >= rc.right || pt.y < rc.top || pt.y >= rc.bottom do continue
		if click && win.SendMessageW(c, win.WM_NCHITTEST, 0, win.MAKELPARAM(pt.x, pt.y)) == win.HTTRANSPARENT do continue
		return c
	}
	return nil
}

_auto_within :: proc(inner, outer: View) -> bool {
	if inner == nil || outer == nil do return false
	return bool(win.IsChild(win.HWND(outer), win.HWND(inner)))
}

_auto_parent :: proc(v: View) -> View {
	p := win.GetParent(win.HWND(v))
	return p == nil || p == g_windows.parking ? nil : View(p)
}

_auto_chrome :: proc(out: ^[dynamic]Auto_Element, allocator: runtime.Allocator) {
	add :: proc(out: ^[dynamic]Auto_Element, b: win.HWND, allocator: runtime.Allocator) {
		if b == nil do return
		r, shown := _auto_rect(View(b))
		if !shown do return
		// A bar button's window text is its title: "Back", "Menu", the action's.
		append(out, Auto_Element{kind = .Chrome, type = "IconButton", tooltip = strings.clone(nav_text(b), allocator), rect = r, view = View(b)})
	}
	add(out, g_windows.nav_back, allocator)
	add(out, g_windows.nav_menu, allocator)
	for b in g_windows.nav_actions do add(out, b, allocator)
}

_auto_chrome_tap :: proc(v: View) -> bool {
	return nav_bar_clicked(win.HWND(v))
}

_auto_focused :: proc() -> View {
	return View(win.GetFocus())
}

// The client area through PrintWindow (PW_RENDERFULLCONTENT: what DWM composes, Direct2D
// included), scaled to `scale` pixels per point, saved as PNG.
_auto_png :: proc(scale: f64, allocator: runtime.Allocator) -> ([]u8, int, int, bool) {
	hwnd := g_windows.parking
	rc: win.RECT
	if hwnd == nil || scale <= 0 || !win.GetClientRect(hwnd, &rc) do return nil, 0, 0, false
	sw, sh := rc.right - rc.left, rc.bottom - rc.top
	if sw <= 0 || sh <= 0 do return nil, 0, 0, false

	dc := win.CreateCompatibleDC(nil)
	defer win.DeleteDC(dc)
	bits: rawptr
	dib := dib_section(sw, sh, &bits)
	if dib == nil do return nil, 0, 0, false
	defer win.DeleteObject(win.HGDIOBJ(dib))
	old := win.SelectObject(dc, win.HGDIOBJ(dib))
	defer win.SelectObject(dc, old)
	if !PrintWindow(hwnd, dc, PW_CLIENTONLY | PW_RENDERFULLCONTENT) do return nil, 0, 0, false
	GdiFlush()

	// Box-sample the device pixels into the points grid × scale; opaque BGRA for GDI+'s ARGB.
	w, h := max(1, int(dp(sw) * scale + 0.5)), max(1, int(dp(sh) * scale + 0.5))
	src := ([^]u8)(bits)
	dst := make([]u8, w * h * 4, nv_heap())
	defer delete(dst, nv_heap())
	fx, fy := f64(sw) / f64(w), f64(sh) / f64(h)
	for y in 0 ..< h {
		y0 := int(f64(y) * fy)
		y1 := max(y0 + 1, min(int(sh), int(f64(y + 1) * fy)))
		for x in 0 ..< w {
			x0 := int(f64(x) * fx)
			x1 := max(x0 + 1, min(int(sw), int(f64(x + 1) * fx)))
			sum: [3]int
			n := 0
			for sy in y0 ..< y1 do for sx in x0 ..< x1 {
				i := (sy * int(sw) + sx) * 4
				sum += {int(src[i]), int(src[i + 1]), int(src[i + 2])}
				n += 1
			}
			o := (y * w + x) * 4
			dst[o], dst[o + 1], dst[o + 2], dst[o + 3] = u8(sum[0] / n), u8(sum[1] / n), u8(sum[2] / n), 255
		}
	}

	img: GpImage
	if GdipCreateBitmapFromScan0(i32(w), i32(h), i32(w * 4), GP_PIXEL_FORMAT_32BPP_ARGB, raw_data(dst), &img) != 0 do return nil, 0, 0, false
	defer GdipDisposeImage(img)
	stream := SHCreateMemStream(nil, 0)
	if stream == nil do return nil, 0, 0, false
	defer stream->Release()
	if GdipSaveImageToStream(img, stream, &PNG_ENCODER, nil) != 0 do return nil, 0, 0, false
	end: win.ULARGE_INTEGER
	if stream->Seek(0, 2, &end) != 0 do return nil, 0, 0, false // STREAM_SEEK_END: the size
	if stream->Seek(0, 0, nil) != 0 do return nil, 0, 0, false
	out := make([]u8, int(end), allocator)
	read: win.ULONG
	if stream->Read(raw_data(out), win.ULONG(len(out)), &read) != 0 || int(read) != len(out) {
		delete(out, allocator)
		return nil, 0, 0, false
	}
	return out, w, h, true
}
