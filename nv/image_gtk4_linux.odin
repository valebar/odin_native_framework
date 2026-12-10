#+build linux:default
#+private
package nv

// GTK 4's image decode (gdk_texture_new_from_bytes, GTK 4.6, downloaded into the cairo surface)
// and widget: a GtkPicture the core sizes (can-shrink, its default), scaling a texture of the
// surface's pixels by content-fit (GTK 4.8), clipped for Cover. GSK draws it as a texture node, so
// a window redraw doesn't re-rasterize it as it does a drawing area's cairo.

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

// GtkContentFit, indexed by Fit.
@(private) picture_fits := [Fit]i32{
	.Contain = 1, // GTK_CONTENT_FIT_CONTAIN
	.Cover   = 2, // GTK_CONTENT_FIT_COVER
	.Fill    = 0, // GTK_CONTENT_FIT_FILL
}

_image_init :: proc(h: ^Image_State) {
	picture := gtk_picture_new()
	gtk_picture_set_content_fit(picture, picture_fits[h.image.fit])
	gtk_widget_set_overflow(picture, .Hidden)
	h.root = View(picture)
	h.view = picture // owned by the tree; a download that lands after the scope died is dropped (image_dispose)
	_image_set_bitmap(h)
}

// A texture of the bitmap's pixels (copied: bitmap_set_rgba refills the surface in place), which
// the picture keeps.
_image_set_bitmap :: proc(h: ^Image_State) {
	texture: ^GdkTexture
	if b := h.bitmap; b != nil {
		surface := (^cairo_surface_t)(b.native)
		cairo_surface_flush(surface)
		stride := cairo_image_surface_get_stride(surface)
		bytes := g_bytes_new(cairo_image_surface_get_data(surface), uint(stride) * uint(b.height))
		texture = gdk_memory_texture_new(i32(b.width), i32(b.height), GDK_MEMORY_B8G8R8A8_PREMULTIPLIED, bytes, uint(stride))
		g_bytes_unref(bytes)
	}
	gtk_picture_set_paintable((^GtkWidget)(h.view), texture)
	if texture != nil do g_object_unref(texture)
}

// cairo's ARGB32 on a little-endian machine.
@(private) GDK_MEMORY_B8G8R8A8_PREMULTIPLIED :: 0

} // when NV_GTK == 4
