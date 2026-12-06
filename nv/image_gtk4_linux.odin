#+build linux:default
#+private
package nv

// GTK 4's image decode (gdk_texture_new_from_bytes, GTK 4.6, downloaded into the cairo surface)
// and widget: a GtkDrawingArea rather than a GtkPicture, since its natural size
// (gtk_drawing_area_set_content_width / height) can then be exactly the requested one.

when NV_GTK == 4 {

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

_image_init :: proc(h: ^Image_Handle) {
	area := gtk_drawing_area_new()
	gtk_drawing_area_set_draw_func(area, rawptr(on_image_draw), h, nil)
	h.root = View(area)
	h.view = area // owned by the tree; a download that lands after the scope died is dropped (image_dispose)
	image_update_size(h)
}

image_update_size :: proc(h: ^Image_Handle) {
	s := image_natural_size(h)
	gtk_drawing_area_set_content_width((^GtkWidget)(h.view), i32(s.x + 0.5))
	gtk_drawing_area_set_content_height((^GtkWidget)(h.view), i32(s.y + 0.5))
}

on_image_draw :: proc "c" (_: ^GtkWidget, cr: ^cairo_t, width, height: i32, user: gpointer) {
	h := (^Image_Handle)(user)
	if h.bitmap == nil do return
	context = h.ctx
	r := image_fit_rect(h.image.fit, h.bitmap, f64(width), f64(height))
	p := Painter{native = cr}
	_draw_image(&p, h.bitmap, r[0], r[1], r[2], r[3], true, 1)
}

} // when NV_GTK == 4
