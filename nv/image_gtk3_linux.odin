#+build linux:default
#+private
package nv

// GTK 3's image decode (a GdkPixbufLoader, painted into the ARGB32 cairo surface the bitmap keeps:
// gdk_cairo_surface_create_from_pixbuf would make an RGB24 one for an opaque image, whose alpha
// byte the GPU canvas reads) and widget: an NVImageArea (gtk3_linux.odin), a drawing area whose
// natural size is the image's.

when NV_GTK == 3 {

_bitmap_decode :: proc(b: ^Bitmap, data: []u8) -> bool {
	loader := gdk_pixbuf_loader_new()
	defer g_object_unref(loader)
	err: ^GError
	ok := bool(gdk_pixbuf_loader_write(loader, raw_data(data), uint(len(data)), &err))
	if err != nil {
		g_error_free(err)
		err = nil
	}
	// Closed either way, or the loader complains as it goes.
	closed := bool(gdk_pixbuf_loader_close(loader, ok ? &err : nil))
	if err != nil do g_error_free(err)
	if !ok || !closed do return false
	pixbuf := gdk_pixbuf_loader_get_pixbuf(loader)
	if pixbuf == nil do return false
	w, h := gdk_pixbuf_get_width(pixbuf), gdk_pixbuf_get_height(pixbuf)
	surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h)
	if cairo_image_surface_get_data(surface) == nil { // an error surface (too large, out of memory)
		cairo_surface_destroy(surface)
		return false
	}
	cr := cairo_create(surface)
	gdk_cairo_set_source_pixbuf(cr, pixbuf, 0, 0) // premultiplies, 3 or 4 channels
	cairo_paint(cr)
	cairo_destroy(cr)
	cairo_surface_flush(surface)
	b.native = surface
	b.width, b.height = int(w), int(h)
	return true
}

_image_init :: proc(h: ^Image_Handle) {
	area := (^GtkWidget)(g_object_new(nv_image_area_type(), nil))
	gtk_widget_show(area)
	g_object_set_data(area, "nv-image", h)
	g_signal_connect(area, "draw", rawptr(on_image_draw), h)
	h.root = View(area)
	h.view = area // owned by the tree; a download that lands after the scope died is dropped (image_dispose)
}

image_update_size :: proc(h: ^Image_Handle) {
	gtk_widget_queue_resize((^GtkWidget)(h.view))
}

on_image_draw :: proc "c" (area: ^GtkWidget, cr: ^cairo_t, user: gpointer) -> gboolean {
	h := (^Image_Handle)(user)
	if h.bitmap == nil do return false
	context = h.ctx
	width, height := f64(gtk_widget_get_allocated_width(area)), f64(gtk_widget_get_allocated_height(area))
	r := image_fit_rect(h.image.fit, h.bitmap, width, height)
	p := Painter{native = cr}
	cairo_save(cr)
	cairo_rectangle(cr, 0, 0, width, height) // a Cover overflow
	cairo_clip(cr)
	_draw_image(&p, h.bitmap, r[0], r[1], r[2], r[3], true, 1)
	cairo_restore(cr)
	return false
}

} // when NV_GTK == 3
