#+build linux:default
#+private
package nv

// GTK 3 on Wayland: a GPU canvas draws GLES 3 into an EGL wl_subsurface under the window (GTK 3's
// GtkGLArea composites the whole window through GL, too slow on the AM62's PowerVR). Its drawing
// area clears its rectangle so the GL shows through; GTK's widgets over it stay on top. Limits: the
// GL clears to the window's background, not what lies under the canvas (a canvas without input,
// an overlay, draws with cairo instead: canvas_linux.odin), and the subsurface isn't clipped by a
// scrolled parent. Without libwayland-egl or EGL GLES 3 the canvas is a GtkGLArea. Every canvas
// draws with one EGL context and one nanovg context (its fonts, atlas and shaders once): a context of
// its own cost ~2 MB of malloc per shown canvas on GTK 3 in a VM.

import gl "vendor:OpenGL"
import egl "vendor:egl"

_ :: gl // GTK 3 only
_ :: egl

when NV_GTK == 3 {

foreign import wl_gdk3 "system:gdk-3"
foreign import wl_gtk3 "system:gtk-3"
foreign import wl_cairo "system:cairo"

@(default_calling_convention = "c")
foreign wl_gdk3 {
	gdk_wayland_window_get_wl_surface     :: proc(w: rawptr) -> rawptr ---
	@(link_name = "gdk_window_set_opaque_region") wl_gdk_set_opaque_region :: proc(w: rawptr, region: rawptr) ---
}

@(default_calling_convention = "c")
foreign wl_gtk3 {
	@(link_name = "gtk_widget_get_toplevel")           wl_gtk_toplevel  :: proc(w: ^GtkWidget) -> ^GtkWidget ---
	@(link_name = "gtk_widget_translate_coordinates")  wl_gtk_translate :: proc(src, dest: ^GtkWidget, x, y: i32, dx, dy: ^i32) -> gboolean ---
	@(link_name = "gtk_style_context_get_background_color") wl_gtk_style_bg :: proc(ctx: rawptr, state: u32, color: ^GdkRGBA3) ---
}

@(default_calling_convention = "c")
foreign wl_cairo {
	@(link_name = "cairo_set_operator") wl_cairo_set_operator :: proc(cr: ^cairo_t, op: i32) ---
}

// Every GPU canvas draws so.
wl_gl_active :: proc() -> bool { return wl_ready() }

wl_gl_init :: proc(h: ^Canvas_State) -> bool {
	if !wl_ready() do return false
	area := gtk_drawing_area_new()
	gtk_widget_show(area)
	g_signal_connect(area, "draw", rawptr(on_wl_draw), h)
	g_signal_connect(area, "unmap", rawptr(on_wl_unmap), h)
	wl_canvas_adopt(h, area, gl_canvas_dispose)
	return true
}

// GTK's paint: the hole in the window's buffer, the subsurface placed, and a frame when it is new
// or resized (redraws otherwise come from the frame clock, wl_gl_render).
@(private = "file")
on_wl_draw :: proc "c" (area: ^GtkWidget, cr: ^cairo_t, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	cairo_save(cr)
	wl_cairo_set_operator(cr, 0) // CAIRO_OPERATOR_CLEAR
	cairo_paint(cr)
	cairo_restore(cr)
	if wl_place(h, area) do wl_gl_render(h)
	return false
}

@(private = "file")
on_wl_unmap :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	wl_drop_surfaces((^Gl_Canvas)(h.extra).wl)
}

// Makes or moves the subsurface to the area's place in the window; true when it needs a frame.
@(private = "file")
wl_place :: proc(h: ^Canvas_State, area: ^GtkWidget) -> bool {
	c := (^Gl_Canvas)(h.extra)
	w := c.wl
	top := wl_gtk_toplevel(area)
	gwin := gtk_widget_get_window(top)
	if gwin == nil do return false
	parent := gdk_wayland_window_get_wl_surface(gwin)
	x, y: i32
	if parent == nil || !wl_gtk_translate(area, top, 0, 0, &x, &y) do return false
	aw, ah := gtk_widget_get_allocated_width(area), gtk_widget_get_allocated_height(area)
	if aw <= 0 || ah <= 0 do return false
	s := max(1, gtk_widget_get_scale_factor(area))
	rgba: GdkRGBA3
	wl_gtk_style_bg(gtk_widget_get_style_context(top), 0, &rgba)
	w.bg = {f32(rgba.r), f32(rgba.g), f32(rgba.b), 1}

	if w.surface != nil && w.parent != parent do wl_drop_surfaces(w)
	fresh := w.surface == nil
	if fresh {
		wl_watch_toplevel(top)
		wl_make_surface(w, parent)
	}
	// Takes effect with the window's next commit, at the end of this paint.
	if fresh || x != w.x || y != w.y {
		g_wl.marshal(w.subsurface, WL_SUBSURFACE_SET_POSITION, nil, g_wl.version(w.subsurface), 0, uintptr(x), uintptr(y), 0, 0)
		w.x, w.y = x, y
	}
	if !fresh && aw == w.w && ah == w.h && s == w.scale do return false
	if fresh || s != w.scale {
		g_wl.marshal(w.surface, WL_SURFACE_SET_BUFFER_SCALE, nil, g_wl.version(w.surface), 0, uintptr(s), 0, 0, 0)
	}
	w.w, w.h, w.scale = aw, ah, s
	if !wl_target(c, aw * s, ah * s) do return false
	g_wl.flush(g_wl.display)
	return true
}

// The window's opaque region would let the compositor skip what lies under it: dropped after each
// time GTK sets it.
@(private = "file")
wl_watch_toplevel :: proc(top: ^GtkWidget) {
	if g_object_get_data(top, "nv-wl-gl") != nil do return
	g_object_set_data(top, "nv-wl-gl", top)
	for sig in ([]cstring{"size-allocate", "style-updated", "state-flags-changed", "realize"}) {
		g_signal_connect_data(top, sig, rawptr(on_wl_top_changed), nil, nil, G_CONNECT_AFTER)
	}
	on_wl_top_changed(top)
}

@(private = "file")
on_wl_top_changed :: proc "c" (top: ^GtkWidget) {
	if gwin := gtk_widget_get_window(top); gwin != nil do wl_gdk_set_opaque_region(gwin, nil)
}

wl_gl_render :: proc(h: ^Canvas_State) {
	c := (^Gl_Canvas)(h.extra)
	w := c.wl
	if w == nil || w.egl_surface == egl.NO_SURFACE || g_wl.ctx == egl.NO_CONTEXT do return
	if !egl.MakeCurrent(g_wl.dpy, w.egl_surface, w.egl_surface, g_wl.ctx) do return
	fb_w, fb_h := w.w * w.scale, w.h * w.scale
	gl.Viewport(0, 0, fb_w, fb_h)
	gl_frame(h, c, w.w, w.h, fb_w, fb_h, w.bg)
	egl.SwapBuffers(g_wl.dpy, w.egl_surface)
}

} // when NV_GTK == 3
