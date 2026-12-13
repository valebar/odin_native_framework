#+build windows
#+private
package nv

// Windows image backend. GDI+ decodes (GdipCreateBitmapFromStream over an SHCreateMemStream copy
// of the bytes, which GDI+ keeps reading from, so the stream lives as long as the bitmap) and
// draws. The widget is an "NVImage" window painted like the canvas. Downloads use WinINet on the
// worker thread (fetch_thread.odin) and come back as WM_NV_FETCHED to the main window. A bitmap
// from pixels is a 32bppARGB GpBitmap (straight alpha, BGRA in memory) written through LockBits.

import "core:strings"
import win "core:sys/windows"

foreign import shlwapi "system:Shlwapi.lib"
foreign import wininet "system:Wininet.lib"

@(private) WM_NV_FETCHED :: win.WM_APP + 2 // lparam: the ^Fetch

@(private) HINTERNET :: rawptr
@(private) INTERNET_OPEN_TYPE_PRECONFIG :: 0
@(private) INTERNET_FLAG_NO_UI          :: 0x0000_0200
@(private) INTERNET_OPTION_CONNECT_TIMEOUT :: 2
@(private) INTERNET_OPTION_SEND_TIMEOUT    :: 5
@(private) INTERNET_OPTION_RECEIVE_TIMEOUT :: 6
@(private) HTTP_QUERY_STATUS_CODE      :: 19
@(private) HTTP_QUERY_FLAG_NUMBER      :: 0x2000_0000
@(private) INTERNET_SERVICE_HTTP       :: 3
@(private) INTERNET_FLAG_SECURE        :: 0x0080_0000
@(private) INTERNET_FLAG_RELOAD        :: 0x8000_0000

@(private) GP_PIXEL_FORMAT_32BPP_ARGB  :: i32(0x0026200A)
@(private) GP_PIXEL_FORMAT_32BPP_PARGB :: i32(0x000E200B)
@(private) GP_IMAGE_LOCK_READ          :: u32(1)
@(private) GP_IMAGE_LOCK_WRITE         :: u32(2)

// A bitmap's id (never reused), for the canvases' uploads (canvas_windows.odin): a freed bitmap's
// address may come back with other pixels, and an upload whose id is no longer live goes. Whether
// the pixels changed is Bitmap.version's.
@(private) g_bitmap_ids: struct {
	next: u64,
	of:   map[^Bitmap]u64,
	live: map[u64]^Bitmap,
}

@(private)
bitmap_register :: proc(b: ^Bitmap) {
	if g_bitmap_ids.of == nil {
		g_bitmap_ids.of = make(map[^Bitmap]u64, nv_heap())
		g_bitmap_ids.live = make(map[u64]^Bitmap, nv_heap())
	}
	g_bitmap_ids.next += 1
	g_bitmap_ids.of[b] = g_bitmap_ids.next
	g_bitmap_ids.live[g_bitmap_ids.next] = b
}

@(private)
bitmap_id :: proc(b: ^Bitmap) -> (id: u64, ok: bool) {
	return g_bitmap_ids.of[b]
}

@(private)
bitmap_live :: proc(id: u64) -> bool {
	return id in g_bitmap_ids.live
}

@(private) GpRect :: struct { x, y, w, h: i32 }

@(private) GpBitmapData :: struct {
	width, height: u32,
	stride:        i32,
	format:        i32,
	scan0:         [^]u8,
	reserved:      uintptr,
}

@(default_calling_convention="system", private)
foreign shlwapi {
	SHCreateMemStream :: proc(pInit: [^]u8, cbInit: win.UINT) -> ^win.IStream ---
}

@(default_calling_convention="system", private)
foreign wininet {
	InternetOpenW       :: proc(agent: win.LPCWSTR, access: win.DWORD, proxy, bypass: win.LPCWSTR, flags: win.DWORD) -> HINTERNET ---
	InternetOpenUrlW    :: proc(h: HINTERNET, url: win.LPCWSTR, headers: win.LPCWSTR, headers_len, flags: win.DWORD, ctx: win.DWORD_PTR) -> HINTERNET ---
	InternetReadFile    :: proc(h: HINTERNET, buf: rawptr, n: win.DWORD, read: ^win.DWORD) -> win.BOOL ---
	InternetCloseHandle :: proc(h: HINTERNET) -> win.BOOL ---
	InternetSetOptionW  :: proc(h: HINTERNET, option: win.DWORD, buf: rawptr, n: win.DWORD) -> win.BOOL ---
	HttpQueryInfoW      :: proc(h: HINTERNET, level: win.DWORD, buf: rawptr, n: ^win.DWORD, index: ^win.DWORD) -> win.BOOL ---
	InternetConnectW    :: proc(h: HINTERNET, server: win.LPCWSTR, port: u16, user, password: win.LPCWSTR, service, flags: win.DWORD, ctx: win.DWORD_PTR) -> HINTERNET ---
	HttpOpenRequestW    :: proc(h: HINTERNET, verb, object, version, referrer: win.LPCWSTR, accept: ^win.LPCWSTR, flags: win.DWORD, ctx: win.DWORD_PTR) -> HINTERNET ---
	HttpSendRequestW    :: proc(h: HINTERNET, headers: win.LPCWSTR, headers_len: win.DWORD, optional: rawptr, optional_len: win.DWORD) -> win.BOOL ---
}

@(private)
_bitmap_decode :: proc(b: ^Bitmap, data: []u8) -> bool {
	stream := SHCreateMemStream(raw_data(data), win.UINT(len(data)))
	if stream == nil do return false
	img: GpImage
	if GdipCreateBitmapFromStream(stream, &img) != 0 {
		(^win.IUnknown)(stream)->Release()
		return false
	}
	w, h: u32
	GdipGetImageWidth(img, &w)
	GdipGetImageHeight(img, &h)
	b.native, b.extra = img, stream
	b.width, b.height = int(w), int(h)
	bitmap_register(b)
	return true
}

// Drawn into a w × h 32bppARGB bitmap, high quality bicubic, which becomes the bitmap; the
// stream the decode read from goes with the old image.
@(private)
_bitmap_scale :: proc(b: ^Bitmap, w, h: int) -> bool {
	img: GpImage
	if GdipCreateBitmapFromScan0(i32(w), i32(h), 0, GP_PIXEL_FORMAT_32BPP_ARGB, nil, &img) != 0 do return false
	g: GpGraphics
	if GdipGetImageGraphicsContext(img, &g) != 0 {
		GdipDisposeImage(img)
		return false
	}
	GdipSetPixelOffsetMode(g, GP_PIXEL_OFFSET_HALF)
	GdipSetInterpolationMode(g, GP_INTERPOLATION_HIGH_QUALITY_BICUBIC)
	// Flipped tiling at the edges: no faint transparent border from the bicubic filter.
	attrs: rawptr
	GdipCreateImageAttributes(&attrs)
	if attrs != nil do GdipSetImageAttributesWrapMode(attrs, GP_WRAP_TILE_FLIP_XY, 0, false)
	ok := GdipDrawImageRectRect(g, b.native, 0, 0, f32(w), f32(h), 0, 0, f32(b.width), f32(b.height), GP_UNIT_PIXEL, attrs, nil, nil) == 0
	if attrs != nil do GdipDisposeImageAttributes(attrs)
	GdipDeleteGraphics(g)
	if !ok {
		GdipDisposeImage(img)
		return false
	}
	GdipDisposeImage(b.native)
	if b.extra != nil do (^win.IUnknown)(b.extra)->Release()
	b.native, b.extra = img, nil
	return true
}

@(private)
_bitmap_free :: proc(b: ^Bitmap) {
	if id, ok := g_bitmap_ids.of[b]; ok {
		delete_key(&g_bitmap_ids.live, id)
		delete_key(&g_bitmap_ids.of, b)
	}
	GdipDisposeImage(b.native)
	if b.extra != nil do (^win.IUnknown)(b.extra)->Release() // a bitmap from pixels has no stream
}

@(private)
_bitmap_rgba :: proc(b: ^Bitmap, pixels: []u8) -> bool {
	if b.native != nil do return bitmap_write_rgba(b.native, b.width, b.height, pixels)
	img: GpImage
	if GdipCreateBitmapFromScan0(i32(b.width), i32(b.height), 0, GP_PIXEL_FORMAT_32BPP_ARGB, nil, &img) != 0 do return false
	if !bitmap_write_rgba(img, b.width, b.height, pixels) {
		GdipDisposeImage(img)
		return false
	}
	b.native = img
	bitmap_register(b)
	return true
}

// RGBA rows into the bitmap's BGRA rows (GDI+ keeps 32bppARGB unpremultiplied, so only R and B swap).
@(private)
bitmap_write_rgba :: proc "contextless" (img: GpImage, w, h: int, pixels: []u8) -> bool {
	rect := GpRect{0, 0, i32(w), i32(h)}
	data: GpBitmapData
	if GdipBitmapLockBits(img, &rect, GP_IMAGE_LOCK_WRITE, GP_PIXEL_FORMAT_32BPP_ARGB, &data) != 0 do return false
	for y in 0 ..< h {
		src := pixels[y * w * 4:][:w * 4]
		dst := data.scan0[int(data.stride) * y:]
		for x in 0 ..< w {
			i := x * 4
			dst[i], dst[i + 1], dst[i + 2], dst[i + 3] = src[i + 2], src[i + 1], src[i], src[i + 3]
		}
	}
	return GdipBitmapUnlockBits(img, &data) == 0
}

// The Image widget's draw (the canvas's is canvas_windows.odin's): the interpolation and pixel
// offset modes are set on its Graphics; the half-pixel offset also keeps a seam off the edges.
@(private)
gdip_draw_image :: proc(g: GpGraphics, b: ^Bitmap, x, y, w, h: f64) {
	GdipDrawImageRect(g, b.native, f32(x), f32(y), f32(w), f32(h))
}

@(private)
_image_init :: proc(h: ^Image_State) {
	wnd := win.CreateWindowExW(0, wstr(CLASS_IMAGE), nil, win.WS_CHILD | win.WS_VISIBLE,
		0, 0, 0, 0, g_windows.parking, nil, g_windows.hinstance, h)
	h.root = View(wnd)
	h.view = rawptr(wnd)
}

// The window is gone once its page popped (a download may finish later).
@(private)
_image_set_bitmap :: proc(h: ^Image_State) {
	wnd := win.HWND(h.view)
	if !win.IsWindow(wnd) do return
	win.InvalidateRect(wnd, nil, false)
}

@(private)
image_paint :: proc(hwnd: win.HWND, h: ^Image_State) {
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
	win.FillRect(mem, &rc, background_brush_of(win.GetParent(hwnd))) // the letterbox shows the background

	if h.bitmap != nil {
		g: GpGraphics
		GdipCreateFromHDC(mem, &g)
		GdipSetPixelOffsetMode(g, GP_PIXEL_OFFSET_HALF)
		GdipSetInterpolationMode(g, GP_INTERPOLATION_HIGH_QUALITY_BICUBIC)
		scale := f32(g_windows.dpi) / 96
		GdipScaleWorldTransform(g, scale, scale, GP_MATRIX_ORDER_PREPEND)
		r := image_fit_rect(h.image.fit, h.bitmap, dp(rc.right), dp(rc.bottom))
		gdip_draw_image(g, h.bitmap, r[0], r[1], r[2], r[3])
		GdipDeleteGraphics(g)
	}

	win.BitBlt(dc, 0, 0, rc.right, rc.bottom, mem, 0, 0, win.SRCCOPY)
}

@(private)
image_proc :: proc "system" (hwnd: win.HWND, msg: win.UINT, wparam: win.WPARAM, lparam: win.LPARAM) -> win.LRESULT {
	if msg == win.WM_NCCREATE {
		cs := (^win.CREATESTRUCTW)(uintptr(lparam))
		win.SetWindowLongPtrW(hwnd, win.GWLP_USERDATA, win.LONG_PTR(uintptr(cs.lpCreateParams)))
	}
	h := (^Image_State)(uintptr(win.GetWindowLongPtrW(hwnd, win.GWLP_USERDATA)))
	if h == nil do return win.DefWindowProcW(hwnd, msg, wparam, lparam)
	context = h.ctx

	switch msg {
	case win.WM_PAINT:
		image_paint(hwnd, h)
		return 0
	case win.WM_ERASEBKGND:
		return 1
	case win.WM_SIZE:
		win.InvalidateRect(hwnd, nil, false)
		return 0
	case win.WM_NCHITTEST:
		if in_tap_row(hwnd) do return win.HTTRANSPARENT
	}
	return win.DefWindowProcW(hwnd, msg, wparam, lparam)
}

// Runs on the worker thread, with its own context: allocates with nv_heap only. The body of any
// status; the status from HttpQueryInfo (none for a file: URL, which counts as 200). A GET goes
// through InternetOpenUrl, any other method (or a body) through HttpOpenRequest on a connection.
@(private)
_http_get :: proc(f: ^Fetch) {
	heap := nv_heap()
	agent := win.utf8_to_wstring(f.user_agent != "" ? f.user_agent : "nv", heap)
	defer free(rawptr(agent), heap)
	wurl := win.utf8_to_wstring(f.url, heap)
	defer free(rawptr(wurl), heap)

	inet := InternetOpenW(agent, INTERNET_OPEN_TYPE_PRECONFIG, nil, nil, 0)
	if inet == nil do return
	defer InternetCloseHandle(inet)
	connect := win.DWORD(f.timeout_ms > 0 ? min(f.timeout_ms, 5000) : 5000)
	InternetSetOptionW(inet, INTERNET_OPTION_CONNECT_TIMEOUT, &connect, size_of(connect))
	if f.timeout_ms > 0 {
		t := win.DWORD(f.timeout_ms)
		InternetSetOptionW(inet, INTERNET_OPTION_SEND_TIMEOUT, &t, size_of(t))
		InternetSetOptionW(inet, INTERNET_OPTION_RECEIVE_TIMEOUT, &t, size_of(t))
	}
	// "Name: value\r\n" lines, as WinINet takes them.
	crlf, _ := strings.replace_all(f.headers, "\n", "\r\n", heap)
	defer delete(crlf, heap)
	wheaders := win.utf8_to_wstring(crlf, heap)
	defer free(rawptr(wheaders), heap)
	headers_len := win.DWORD(crlf != "" ? 0xFFFF_FFFF : 0) // -1: zero-terminated

	req, connection: HINTERNET
	defer if connection != nil do InternetCloseHandle(connection) // after req's: the read needs it
	if (f.method == "" || f.method == "GET") && len(f.body) == 0 {
		req = InternetOpenUrlW(inet, wurl, crlf != "" ? wheaders : nil, headers_len, INTERNET_FLAG_NO_UI | INTERNET_FLAG_RELOAD, 0)
	} else {
		secure, host, port, object, ok := url_split(f.url)
		if !ok do return
		whost := win.utf8_to_wstring(host, heap)
		defer free(rawptr(whost), heap)
		connection = InternetConnectW(inet, whost, port, nil, nil, INTERNET_SERVICE_HTTP, 0, 0)
		if connection == nil do return
		wverb := win.utf8_to_wstring(f.method, heap)
		defer free(rawptr(wverb), heap)
		wobject := win.utf8_to_wstring(object, heap)
		defer free(rawptr(wobject), heap)
		flags := win.DWORD(INTERNET_FLAG_NO_UI | INTERNET_FLAG_RELOAD) | (secure ? INTERNET_FLAG_SECURE : 0)
		req = HttpOpenRequestW(connection, wverb, wobject, nil, nil, nil, flags, 0)
		if req == nil do return
		if !HttpSendRequestW(req, crlf != "" ? wheaders : nil, headers_len, raw_data(f.body), win.DWORD(len(f.body))) {
			InternetCloseHandle(req)
			return
		}
	}
	if req == nil do return
	defer InternetCloseHandle(req)

	out := make([dynamic]u8, heap)
	buf: [16 * 1024]u8
	for {
		n: win.DWORD
		if !InternetReadFile(req, &buf[0], len(buf), &n) {
			delete(out)
			return
		}
		if n == 0 do break
		append(&out, ..buf[:n])
	}
	code: win.DWORD
	size := win.DWORD(size_of(code))
	f.status = HttpQueryInfoW(req, HTTP_QUERY_STATUS_CODE | HTTP_QUERY_FLAG_NUMBER, &code, &size, nil) ? int(code) : 200
	f.data = out[:]
}

// The shell's handler for the URL (the default browser).
@(private)
_open_url :: proc(url: string) -> bool {
	w := win.utf8_to_wstring(url, context.temp_allocator)
	return uintptr(win.ShellExecuteW(nil, win.utf8_to_wstring("open", context.temp_allocator), w, nil, nil, win.SW_SHOWNORMAL)) > 32
}

@(private)
_open_settings :: proc(actions: []string) -> bool {
	return false
}

// CF_UNICODETEXT in a movable global block, which the clipboard owns once set.
@(private)
_clipboard_set :: proc(text: string) -> bool {
	w := win.utf8_to_utf16(text, context.temp_allocator)
	if !win.OpenClipboard(g_windows.root) do return false
	defer win.CloseClipboard()
	win.EmptyClipboard()
	size := (len(w) + 1) * size_of(u16)
	mem := win.GlobalAlloc(win.GMEM_MOVEABLE, win.SIZE_T(size))
	if mem == nil do return false
	dst := ([^]u16)(win.GlobalLock(win.HGLOBAL(mem)))
	if dst == nil {
		win.GlobalFree(mem)
		return false
	}
	copy(dst[:len(w)], w)
	dst[len(w)] = 0
	win.GlobalUnlock(win.HGLOBAL(mem))
	if win.SetClipboardData(win.CF_UNICODETEXT, win.HANDLE(mem)) == nil {
		win.GlobalFree(mem)
		return false
	}
	return true
}

@(private)
_post_main :: proc(f: ^Fetch) {
	win.PostMessageW(g_windows.parking, WM_NV_FETCHED, 0, win.LPARAM(uintptr(f)))
}
