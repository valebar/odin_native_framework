#+build linux:default
#+private
package nv

// Linux image backend. GTK decodes (image_gtk4_linux.odin / image_gtk3_linux.odin), and the pixels
// go once into a cairo image surface, which is all the bitmap keeps: the canvas draws it with
// cairo, GTK 4's widget is a GtkPicture of a texture made from it, GTK 3's a drawing area. Downloads use libcurl on the worker thread (fetch_thread.odin) and come back through
// g_idle_add_full at the paint's priority, which is thread-safe.

import "base:runtime"
import "core:strings"

foreign import curl "system:curl"

@(private) CURL_GLOBAL_DEFAULT    :: i64(3)
@(private) CURLOPT_WRITEDATA      :: i32(10001)
@(private) CURLOPT_URL            :: i32(10002)
@(private) CURLOPT_USERAGENT      :: i32(10018)
@(private) CURLOPT_WRITEFUNCTION  :: i32(20011)
@(private) CURLOPT_NOBODY         :: i32(44)
@(private) CURLOPT_FOLLOWLOCATION :: i32(52)
@(private) CURLOPT_NOSIGNAL       :: i32(99)
@(private) CURLOPT_TIMEOUT_MS     :: i32(155)
@(private) CURLOPT_CONNECTTIMEOUT_MS :: i32(156)
@(private) CURLOPT_POSTFIELDS     :: i32(10015)
@(private) CURLOPT_HTTPHEADER     :: i32(10023)
@(private) CURLOPT_CUSTOMREQUEST  :: i32(10036)
@(private) CURLOPT_POSTFIELDSIZE_LARGE :: i32(30120)
@(private) CURLINFO_RESPONSE_CODE :: i32(0x200002)

@(default_calling_convention="c", private)
foreign curl {
	curl_global_init  :: proc(flags: i64) -> i32 ---
	curl_easy_init    :: proc() -> rawptr ---
	curl_easy_setopt  :: proc(handle: rawptr, option: i32, #c_vararg args: ..any) -> i32 ---
	curl_easy_perform :: proc(handle: rawptr) -> i32 ---
	curl_easy_getinfo :: proc(handle: rawptr, info: i32, #c_vararg args: ..any) -> i32 ---
	curl_easy_cleanup :: proc(handle: rawptr) ---
	curl_slist_append :: proc(list: rawptr, s: cstring) -> rawptr ---
	curl_slist_free_all :: proc(list: rawptr) ---
}

@(private)
_bitmap_free :: proc(b: ^Bitmap) {
	cairo_surface_destroy((^cairo_surface_t)(b.native))
}

// Painted into a w × h ARGB32 surface (cairo's default GOOD filter), which becomes the bitmap.
@(private)
_bitmap_scale :: proc(b: ^Bitmap, w, h: int) -> bool {
	src := (^cairo_surface_t)(b.native)
	surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, i32(w), i32(h))
	if cairo_image_surface_get_data(surface) == nil { // an error surface (out of memory)
		cairo_surface_destroy(surface)
		return false
	}
	cr := cairo_create(surface)
	cairo_scale(cr, f64(w) / f64(b.width), f64(h) / f64(b.height))
	cairo_set_source_surface(cr, src, 0, 0)
	cairo_pattern_set_extend(cairo_get_source(cr), CAIRO_EXTEND_PAD) // edges stay opaque
	cairo_paint_with_alpha(cr, 1)
	cairo_destroy(cr)
	cairo_surface_flush(surface)
	cairo_surface_destroy(src)
	b.native = surface
	return true
}

@(private)
_draw_image :: proc(p: ^Painter, b: ^Bitmap, x, y, w, h: f64, smooth: bool, alpha: f32) {
	if gl_of(p) != nil { gl_draw_image(p, b, x, y, w, h, smooth, alpha); return }
	cr := (^cairo_t)(p.native)
	cairo_save(cr)
	cairo_translate(cr, x, y)
	cairo_scale(cr, w / f64(b.width), h / f64(b.height))
	cairo_set_source_surface(cr, (^cairo_surface_t)(b.native), 0, 0)
	if !smooth do cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_NEAREST)
	cairo_new_path(cr)
	cairo_rectangle(cr, 0, 0, f64(b.width), f64(b.height))
	if alpha < 1 {
		cairo_clip(cr)
		cairo_paint_with_alpha(cr, f64(alpha))
	} else {
		cairo_fill(cr)
	}
	cairo_restore(cr)
}


// Runs on the worker thread, with its own context: allocates with nv_heap only. The body of any
// status (no FAILONERROR) and the status from CURLINFO_RESPONSE_CODE. The method, headers and body
// as http_request gave them.
@(private)
_http_get :: proc(f: ^Fetch) {
	heap := nv_heap()
	curl_url := strings.clone_to_cstring(f.url, heap)
	defer delete(curl_url, heap)
	agent := strings.clone_to_cstring(f.user_agent, heap)
	defer delete(agent, heap)
	c := curl_easy_init()
	if c == nil do return
	defer curl_easy_cleanup(c)

	out := make([dynamic]u8, heap)
	curl_easy_setopt(c, CURLOPT_URL, curl_url)
	if f.user_agent != "" do curl_easy_setopt(c, CURLOPT_USERAGENT, agent)
	curl_easy_setopt(c, CURLOPT_FOLLOWLOCATION, i64(1))
	curl_easy_setopt(c, CURLOPT_NOSIGNAL, i64(1)) // no SIGALRM on a thread
	curl_easy_setopt(c, CURLOPT_CONNECTTIMEOUT_MS, i64(f.timeout_ms > 0 ? min(f.timeout_ms, 5000) : 5000))
	if f.timeout_ms > 0 do curl_easy_setopt(c, CURLOPT_TIMEOUT_MS, i64(f.timeout_ms))
	curl_easy_setopt(c, CURLOPT_WRITEFUNCTION, rawptr(curl_write))
	curl_easy_setopt(c, CURLOPT_WRITEDATA, rawptr(&out))
	method := strings.clone_to_cstring(f.method, heap)
	defer delete(method, heap)
	// HEAD as NOBODY: a custom HEAD would wait for the body its Content-Length announces.
	if f.method == "HEAD" do curl_easy_setopt(c, CURLOPT_NOBODY, i64(1))
	else if f.method != "" && f.method != "GET" do curl_easy_setopt(c, CURLOPT_CUSTOMREQUEST, method)
	// A body, or a method that has one even when empty: curl then sends a Content-Length.
	if len(f.body) > 0 || f.method == "POST" || f.method == "PUT" || f.method == "PATCH" {
		curl_easy_setopt(c, CURLOPT_POSTFIELDS, len(f.body) > 0 ? rawptr(raw_data(f.body)) : rawptr(raw_data(string(""))))
		curl_easy_setopt(c, CURLOPT_POSTFIELDSIZE_LARGE, i64(len(f.body)))
	}
	headers: rawptr
	defer if headers != nil do curl_slist_free_all(headers)
	rest := f.headers
	for name, value in http_header_next(&rest) {
		joined := strings.concatenate({name, ": ", value}, heap)
		line := strings.clone_to_cstring(joined, heap)
		headers = curl_slist_append(headers, line) // copies the line
		delete(line, heap)
		delete(joined, heap)
	}
	if headers != nil do curl_easy_setopt(c, CURLOPT_HTTPHEADER, headers)
	if curl_easy_perform(c) != 0 {
		delete(out)
		return
	}
	code: i64 // a C long: 64 bits on LP64 Linux
	curl_easy_getinfo(c, CURLINFO_RESPONSE_CODE, &code)
	f.status = code > 0 ? int(code) : 200 // 0 for a file: URL
	f.data = out[:]
}

@(private)
_open_url :: proc(url: string) -> bool {
	return gx_open_uri(strings.clone_to_cstring(url, context.temp_allocator))
}

@(private)
_open_settings :: proc(actions: []string) -> bool {
	return false
}

@(private)
_clipboard_set :: proc(text: string) -> bool {
	return gx_clipboard_set_text(strings.clone_to_cstring(text, context.temp_allocator))
}

@(private)
curl_write :: proc "c" (ptr: [^]u8, size, nmemb: uint, user: rawptr) -> uint {
	context = runtime.default_context()
	append((^[dynamic]u8)(user), ..ptr[:size * nmemb])
	return size * nmemb
}

@(private)
_post_main :: proc(f: ^Fetch) {
	g_idle_add_full(GDK_PRIORITY_REDRAW, fetch_idle, f, nil) // as _post_timer
}

@(private)
fetch_idle :: proc "c" (data: gpointer) -> gboolean {
	f := (^Fetch)(data)
	context = f.ctx
	fetch_notify(f)
	return G_SOURCE_REMOVE
}

// Pixels go into the same kind of cairo surface a decode makes, so drawing needs nothing new.
@(private)
_bitmap_rgba :: proc(b: ^Bitmap, pixels: []u8) -> bool {
	if b.native != nil {
		surface_fill_rgba((^cairo_surface_t)(b.native), b.width, b.height, pixels)
		return true
	}
	surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, i32(b.width), i32(b.height))
	if cairo_image_surface_get_data(surface) == nil { // an error surface (too large, out of memory)
		cairo_surface_destroy(surface)
		return false
	}
	b.native = surface
	surface_fill_rgba(surface, b.width, b.height, pixels)
	return true
}

// Straight RGBA bytes into cairo's ARGB32: premultiplied, one native-endian 0xAARRGGBB word per
// pixel, rows `stride` bytes apart.
@(private)
surface_fill_rgba :: proc "contextless" (surface: ^cairo_surface_t, w, h: int, pixels: []u8) {
	cairo_surface_flush(surface)
	data := cairo_image_surface_get_data(surface)
	stride := int(cairo_image_surface_get_stride(surface))
	for y in 0 ..< h {
		row := ([^]u32)(&data[y * stride])
		src := pixels[y * w * 4:]
		for x in 0 ..< w {
			r, g, bl, a := u32(src[x * 4]), u32(src[x * 4 + 1]), u32(src[x * 4 + 2]), u32(src[x * 4 + 3])
			if a < 255 {
				r, g, bl = (r * a + 127) / 255, (g * a + 127) / 255, (bl * a + 127) / 255
			}
			row[x] = a << 24 | r << 16 | g << 8 | bl
		}
	}
	cairo_surface_mark_dirty(surface)
}
