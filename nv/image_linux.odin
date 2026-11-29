#+build linux:default
#+private
package nv

// Linux image backend. GTK decodes (gdk_texture_new_from_bytes, GTK 4.6), and the pixels are
// downloaded once into a cairo image surface, which is all the bitmap keeps: both the canvas and
// the widget draw with cairo. The widget is a GtkDrawingArea rather than a GtkPicture, since its
// natural size (gtk_drawing_area_set_content_width / height) can then be exactly the requested
// one. Downloads use libcurl on the worker thread (fetch_thread.odin) and come back through
// g_idle_add, which is thread-safe.

import "base:runtime"
import "core:strings"

foreign import curl "system:curl"

@(private) CURL_GLOBAL_DEFAULT    :: i64(3)
@(private) CURLOPT_WRITEDATA      :: i32(10001)
@(private) CURLOPT_URL            :: i32(10002)
@(private) CURLOPT_USERAGENT      :: i32(10018)
@(private) CURLOPT_WRITEFUNCTION  :: i32(20011)
@(private) CURLOPT_FOLLOWLOCATION :: i32(52)
@(private) CURLOPT_NOSIGNAL       :: i32(99)
@(private) CURLOPT_TIMEOUT_MS     :: i32(155)
@(private) CURLOPT_CONNECTTIMEOUT_MS :: i32(156)
@(private) CURLINFO_RESPONSE_CODE :: i32(0x200002)

@(default_calling_convention="c", private)
foreign curl {
	curl_global_init  :: proc(flags: i64) -> i32 ---
	curl_easy_init    :: proc() -> rawptr ---
	curl_easy_setopt  :: proc(handle: rawptr, option: i32, #c_vararg args: ..any) -> i32 ---
	curl_easy_perform :: proc(handle: rawptr) -> i32 ---
	curl_easy_getinfo :: proc(handle: rawptr, info: i32, #c_vararg args: ..any) -> i32 ---
	curl_easy_cleanup :: proc(handle: rawptr) ---
}

@(private)
_bitmap_decode :: proc(b: ^Bitmap, data: []u8) -> bool {
	bytes := g_bytes_new(raw_data(data), uint(len(data)))
	defer g_bytes_unref(bytes)
	err: ^GError
	texture := gdk_texture_new_from_bytes(bytes, &err)
	if texture == nil {
		if err != nil do g_error_free(err)
		return false
	}
	defer g_object_unref(texture)
	w, h := gdk_texture_get_width(texture), gdk_texture_get_height(texture)
	surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h)
	gdk_texture_download(texture, cairo_image_surface_get_data(surface), uint(cairo_image_surface_get_stride(surface)))
	cairo_surface_mark_dirty(surface)
	b.native = surface
	b.width, b.height = int(w), int(h)
	return true
}

@(private)
_bitmap_free :: proc(b: ^Bitmap) {
	cairo_surface_destroy((^cairo_surface_t)(b.native))
}

@(private)
_draw_image :: proc(p: ^Painter, b: ^Bitmap, x, y, w, h: f64, smooth := true) {
	if gl_of(p) != nil { gl_draw_image(p, b, x, y, w, h, smooth); return }
	cr := (^cairo_t)(p.native)
	cairo_save(cr)
	cairo_translate(cr, x, y)
	cairo_scale(cr, w / f64(b.width), h / f64(b.height))
	cairo_set_source_surface(cr, (^cairo_surface_t)(b.native), 0, 0)
	if !smooth do cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_NEAREST)
	cairo_new_path(cr)
	cairo_rectangle(cr, 0, 0, f64(b.width), f64(b.height))
	cairo_fill(cr)
	cairo_restore(cr)
}

@(private)
_image_init :: proc(h: ^Image_Handle) {
	area := gtk_drawing_area_new()
	gtk_drawing_area_set_draw_func(area, rawptr(on_image_draw), h, nil)
	h.root = View(area)
	h.view = area // owned by the tree; a download that lands after the scope died is dropped (image_dispose)
	image_update_size(h)
}

@(private)
_image_set_bitmap :: proc(h: ^Image_Handle) {
	image_update_size(h)
	gtk_widget_queue_draw((^GtkWidget)(h.view))
}

@(private)
image_update_size :: proc(h: ^Image_Handle) {
	s := image_natural_size(h)
	gtk_drawing_area_set_content_width((^GtkWidget)(h.view), i32(s.x + 0.5))
	gtk_drawing_area_set_content_height((^GtkWidget)(h.view), i32(s.y + 0.5))
}

@(private)
on_image_draw :: proc "c" (_: ^GtkWidget, cr: ^cairo_t, width, height: i32, user: gpointer) {
	h := (^Image_Handle)(user)
	if h.bitmap == nil do return
	context = h.ctx
	r := image_fit_rect(h.image.fit, h.bitmap, f64(width), f64(height))
	p := Painter{native = cr}
	_draw_image(&p, h.bitmap, r[0], r[1], r[2], r[3])
}

// Runs on the worker thread, with its own context: allocates with nv_heap only. The body of any
// status (no FAILONERROR) and the status from CURLINFO_RESPONSE_CODE.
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
	if curl_easy_perform(c) != 0 {
		delete(out)
		return
	}
	code: i64 // a C long: 64 bits on LP64 Linux
	curl_easy_getinfo(c, CURLINFO_RESPONSE_CODE, &code)
	f.status = code > 0 ? int(code) : 200 // 0 for a file: URL
	f.data = out[:]
}

// The desktop's handler for the URI (gtk_show_uri: asynchronous, no answer).
@(private)
_open_url :: proc(url: string) -> bool {
	gtk_show_uri(g_linux.window, strings.clone_to_cstring(url, context.temp_allocator), 0)
	return true
}

@(private)
_open_settings :: proc(actions: []string) -> bool {
	return false
}

@(private)
_clipboard_set :: proc(text: string) -> bool {
	display := gdk_display_get_default()
	if display == nil do return false
	gdk_clipboard_set_text(gdk_display_get_clipboard(display), strings.clone_to_cstring(text, context.temp_allocator))
	return true
}

@(private)
curl_write :: proc "c" (ptr: [^]u8, size, nmemb: uint, user: rawptr) -> uint {
	context = runtime.default_context()
	append((^[dynamic]u8)(user), ..ptr[:size * nmemb])
	return size * nmemb
}

@(private)
_post_main :: proc(f: ^Fetch) {
	g_idle_add(fetch_idle, f)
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
	surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, i32(b.width), i32(b.height))
	if cairo_image_surface_get_data(surface) == nil { // an error surface (too large, out of memory)
		cairo_surface_destroy(surface)
		return false
	}
	b.native = surface
	surface_fill_rgba(surface, b.width, b.height, pixels)
	return true
}

@(private)
_bitmap_set_rgba :: proc(b: ^Bitmap, pixels: []u8) -> bool {
	surface_fill_rgba((^cairo_surface_t)(b.native), b.width, b.height, pixels)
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
