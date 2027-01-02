#+build linux:default
#+private
package nv

// GTK 4 on Wayland, Canvas.direct: the canvas draws GLES 3 into a wl_subsurface under the window
// instead of a GtkGLArea, whose texture GTK composites into the window's picture, at whole-number
// scales only (5120 pixels across for a 3840 wide screen at 1.5). Here
//   - its pixels are the screen's at any scale (gdk_surface_get_scale and a wp_viewport),
//   - GTK draws nothing while only the canvas changes, and the compositor takes the picture as it is,
//   - frames follow the compositor's wl_surface.frame: GTK's own frame clock knows the monitor's
//     pace only while GTK itself draws, and guesses 60 Hz otherwise.
// Its widget clears its rectangle in the window's picture (gtk_snapshot_push_composite, GTK 4.22);
// widgets over it stay on top. Not for a canvas in a scroll or under a transition: the subsurface
// follows layout only, and it is opaque. Without Wayland, wp_viewporter, GTK 4.22 or EGL's GLES 3
// the canvas is a GtkGLArea (canvas_direct tells).

import "base:runtime"
import "core:dynlib"
import "core:log"
import "core:math"

import gl "vendor:OpenGL"
import egl "vendor:egl"

_ :: runtime // GTK 4 only
_ :: dynlib
_ :: log
_ :: math
_ :: gl
_ :: egl

when NV_GTK == 4 {

foreign import wl_gtk4 "system:gtk-4"

@(private = "file") Graphene_Rect :: struct { x, y, w, h: f32 }

@(private = "file", default_calling_convention = "c")
foreign wl_gtk4 {
	gtk_widget_get_type             :: proc() -> GType ---
	gtk_widget_get_native           :: proc(w: ^GtkWidget) -> ^GtkWidget ---
	gtk_widget_get_frame_clock      :: proc(w: ^GtkWidget) -> rawptr ---
	gtk_widget_translate_coordinates :: proc(src, dest: ^GtkWidget, x, y: f64, dx, dy: ^f64) -> gboolean ---
	gtk_native_get_surface          :: proc(native: ^GtkWidget) -> rawptr ---
	gtk_native_get_surface_transform :: proc(native: ^GtkWidget, x, y: ^f64) ---
	gtk_snapshot_append_color       :: proc(s: rawptr, color: ^GdkRGBA4, bounds: ^Graphene_Rect) ---
	gtk_snapshot_pop                :: proc(s: rawptr) ---
	gdk_wayland_surface_get_wl_surface :: proc(s: rawptr) -> rawptr ---
}

@(private = "file") GSK_PORTER_DUFF_CLEAR :: i32(11)

// Newer than the GTK 4 nv needs, so looked up: it still starts with an older one.
@(private = "file") push_composite: proc "c" (snapshot: rawptr, op: i32) // GTK 4.22
@(private = "file") surface_get_scale: proc "c" (surface: rawptr) -> f64  // GTK 4.12
@(private = "file") newer_tried: bool

@(private = "file")
have_newer_gtk :: proc() -> bool {
	if !newer_tried {
		newer_tried = true
		if lib, ok := dynlib.load_library("libgtk-4.so.1"); ok {
			if p, found := dynlib.symbol_address(lib, "gtk_snapshot_push_composite"); found do push_composite = auto_cast p
			if p, found := dynlib.symbol_address(lib, "gdk_surface_get_scale"); found do surface_get_scale = auto_cast p
		}
	}
	return push_composite != nil && surface_get_scale != nil
}

// Only canvases that ask for it (Canvas.direct) draw so.
wl_gl_active :: proc() -> bool { return false }

wl_gl_init :: proc(h: ^Canvas_State) -> bool {
	if !h.canvas.direct do return false
	if !gx_is_wayland() do return false
	if !have_newer_gtk() {
		log.warn("a direct canvas needs GTK 4.22; it draws through a GtkGLArea")
		return false
	}
	if !wl_ready() do return false
	if g_wl.viewporter == nil {
		log.warn("a direct canvas needs the compositor's wp_viewporter; it draws through a GtkGLArea")
		return false
	}
	area := (^GtkWidget)(g_object_new(direct_type(), nil))
	g_object_set_data(area, "nv-canvas", h)
	g_signal_connect(area, "map", rawptr(on_direct_map), h)
	g_signal_connect(area, "unmap", rawptr(on_direct_unmap), h)
	wl_canvas_adopt(h, area, direct_dispose)
	h.direct = true
	return true
}

@(private = "file")
direct_dispose :: proc(data: rawptr) {
	h := (^Canvas_State)(data)
	watch_clock(h, nil)
	g_object_set_data(h.view, "nv-canvas", nil) // GTK may still show the widget
	was := context_save()
	defer context_restore(was)
	gl_canvas_dispose(h)
}

// A plain widget with a snapshot of its own. Its place in GtkWidgetClass (gtkwidget.h) is ABI.
@(private = "file")
direct_type :: proc() -> GType {
	@(static) type: GType
	if type == 0 do type = gx_subclass(gtk_widget_get_type(), "NVDirectCanvas", direct_class_init)
	return type
}

@(private = "file")
direct_class_init :: proc "c" (class: rawptr, _: rawptr) {
	context = runtime.default_context()
	q: GTypeQuery
	g_type_query(g_object_get_type(), &q)
	SNAPSHOT :: 23 // show, hide, map, unmap, .. system_setting_changed come before it
	([^]rawptr)(uintptr(class) + uintptr(q.class_size))[SNAPSHOT] = rawptr(on_direct_snapshot)
}

// GTK's paint: the hole in the window's picture, the subsurface placed, and a frame when it is new
// or resized (the other redraws come from wl_gl_render).
@(private = "file")
on_direct_snapshot :: proc "c" (area: ^GtkWidget, snapshot: rawptr) {
	h := (^Canvas_State)(g_object_get_data(area, "nv-canvas"))
	if h == nil do return
	context = h.ctx
	bounds := Graphene_Rect{0, 0, f32(gtk_widget_get_width(area)), f32(gtk_widget_get_height(area))}
	black := GdkRGBA4{0, 0, 0, 1}
	push_composite(snapshot, GSK_PORTER_DUFF_CLEAR)
	gtk_snapshot_append_color(snapshot, &black, &bounds) // where
	gtk_snapshot_pop(snapshot)
	gtk_snapshot_append_color(snapshot, &black, &bounds) // what, which CLEAR ignores
	gtk_snapshot_pop(snapshot)
	if direct_place(h, area) do direct_frame(h)
}

@(private = "file")
on_direct_map :: proc "c" (area: ^GtkWidget, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	watch_clock(h, gtk_widget_get_frame_clock(area))
	gtk_widget_queue_draw(area)
}

@(private = "file")
on_direct_unmap :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	watch_clock(h, nil)
	wl_drop_surfaces((^Gl_Canvas)(h.extra).wl)
}

// GTK keeps a widget's snapshot when only its parents move: the clock's layout phase tells.
@(private = "file")
watch_clock :: proc(h: ^Canvas_State, clock: rawptr) {
	w := (^Gl_Canvas)(h.extra).wl
	if w.clock == clock do return
	if w.clock != nil {
		g_signal_handlers_disconnect_matched(w.clock, G_SIGNAL_MATCH_DATA, 0, 0, nil, nil, h)
		g_object_unref(w.clock)
	}
	w.clock = clock
	if clock != nil {
		g_object_ref(clock)
		g_signal_connect_data(clock, "layout", rawptr(on_direct_layout), h, nil, G_CONNECT_AFTER)
	}
}

@(private = "file")
on_direct_layout :: proc "c" (_: rawptr, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	w := (^Gl_Canvas)(h.extra).wl
	if w.surface != nil && direct_place(h, (^GtkWidget)(h.view)) do direct_frame(h) // else the snapshot makes it
}

// One side of the canvas, from `lo` to `hi` points, for a surface whose edges lie on whole pixels:
// at 1.5 an odd point is half a pixel, which would blur the whole picture. It reaches up to four
// points further then (1.2 and 1.6 have a whole pixel every five), under the window's other widgets,
// never out of the window (from `least` to `most`: GDK's surface is larger, and what lies under the
// window's shadow would show).
// In points its start and length; in pixels its length and where in it the canvas starts and ends.
direct_span :: proc(lo, hi, least, most: i32, scale: f64) -> (start, length, pixels, from, to: i32) {
	whole :: proc(v: i32, scale: f64) -> bool {
		px := f64(v) * scale
		return abs(px - math.round(px)) < 0.01
	}
	a, b := lo, hi
	for d in i32(0) ..= 4 do if lo - d >= least && whole(lo - d, scale) {
		a = lo - d
		break
	}
	for d in i32(0) ..= 4 do if hi + d <= most && whole(hi + d, scale) {
		b = hi + d
		break
	}
	pixels = max(i32(math.round(f64(b - a) * scale)), 1)
	from = i32(math.floor(f64(lo - a) * scale + 0.01))
	to = clamp(i32(math.ceil(f64(hi - a) * scale - 0.01)), from + 1, pixels)
	return a, b - a, pixels, from, to
}

// Makes or moves the subsurface to the area's place in the window; true when it needs a frame.
@(private = "file")
direct_place :: proc(h: ^Canvas_State, area: ^GtkWidget) -> bool {
	c := (^Gl_Canvas)(h.extra)
	w := c.wl
	native := gtk_widget_get_native(area)
	if native == nil do return false
	gsurface := gtk_native_get_surface(native)
	if gsurface == nil do return false
	parent := gdk_wayland_surface_get_wl_surface(gsurface)
	x, y, off_x, off_y: f64
	if parent == nil || !gtk_widget_translate_coordinates(area, native, 0, 0, &x, &y) do return false
	gtk_native_get_surface_transform(native, &off_x, &off_y)
	aw, ah := gtk_widget_get_width(area), gtk_widget_get_height(area)
	if aw <= 0 || ah <= 0 do return false
	scale := surface_get_scale(gsurface)
	if scale <= 0 do scale = 1
	left, top := i32(math.round(x + off_x)), i32(math.round(y + off_y))
	in_x, in_y := i32(math.round(off_x)), i32(math.round(off_y)) // the window in its surface
	sx, sw, pw, x0, x1 := direct_span(left, left + aw, in_x, in_x + gtk_widget_get_width(native), scale)
	sy, sh, ph, y0, y1 := direct_span(top, top + ah, in_y, in_y + gtk_widget_get_height(native), scale)

	if w.surface != nil && w.parent != parent do wl_drop_surfaces(w)
	fresh := w.surface == nil
	if fresh {
		wl_make_surface(w, parent)
		w.viewport = g_wl.marshal(g_wl.viewporter, WP_VIEWPORTER_GET_VIEWPORT, &wl_viewport_iface, 1, 0, 0, uintptr(w.surface), 0, 0)
	}
	// Takes effect with the window's next commit: at the end of this paint, or of one asked for.
	if fresh || sx != w.x || sy != w.y {
		wl_request(w.subsurface, WL_SUBSURFACE_SET_POSITION, uintptr(sx), uintptr(sy))
		w.x, w.y = sx, sy
		if !fresh do gtk_widget_queue_draw(area)
	}
	at := [4]i32{x0, ph - y1, x1 - x0, y1 - y0}
	if !fresh && sw == w.w && sh == w.h && w.size == {pw, ph} && w.at == at do return false
	wl_request(w.viewport, WP_VIEWPORT_SET_DESTINATION, uintptr(sw), uintptr(sh))
	region := g_wl.marshal(g_wl.compositor, WL_COMPOSITOR_CREATE_REGION, g_wl.region_iface, g_wl.version(g_wl.compositor), 0, 0, 0, 0, 0)
	wl_request(region, WL_REGION_ADD, 0, 0, uintptr(sw), uintptr(sh))
	wl_request(w.surface, WL_SURFACE_SET_OPAQUE_REGION, uintptr(region))
	wl_request(region, WL_REGION_DESTROY, flags = WL_MARSHAL_FLAG_DESTROY)
	w.w, w.h, w.size, w.at = sw, sh, {pw, ph}, at
	return true
}

// The GL context that is current, and its surfaces. GDK keeps track of its own, and GTK counts on
// one staying current between paints (its Vulkan renderer deletes a GtkGLArea's old textures without
// making one so, and libepoxy aborts when there is none), so whatever is found is put back.
@(private = "file")
Saved_Context :: struct {
	dpy:        egl.Display,
	draw, read: egl.Surface,
	ctx:        egl.Context,
}

@(private = "file")
context_save :: proc() -> Saved_Context {
	return {egl.GetCurrentDisplay(), egl.GetCurrentSurface(egl.DRAW), egl.GetCurrentSurface(egl.READ), egl.GetCurrentContext()}
}

@(private = "file")
context_restore :: proc(s: Saved_Context) {
	if s.ctx != egl.NO_CONTEXT && egl.MakeCurrent(s.dpy, s.draw, s.read, s.ctx) do return
	egl.MakeCurrent(g_wl.dpy, egl.NO_SURFACE, egl.NO_SURFACE, egl.NO_CONTEXT)
}

// Draws and hands over one frame now.
@(private = "file")
direct_frame :: proc(h: ^Canvas_State) {
	callback_enter() // keeps h alive when on_draw pops its page
	defer callback_exit()
	c := (^Gl_Canvas)(h.extra)
	w := c.wl
	// A popped page sliding out no longer draws: its picture stays instead of a cleared one.
	if w.egl_surface != egl.NO_SURFACE && !scope_live(h.scope) do return
	was := context_save()
	defer context_restore(was)
	if !wl_target(c, w.size.x, w.size.y) do return
	if w.frame == nil do direct_await(h) // before on_draw: a redraw it asks for waits for this
	w.wanted = false
	area := (^GtkWidget)(h.view)
	gl.Viewport(w.at[0], w.at[1], w.at[2], w.at[3])
	gl_frame(h, c, gtk_widget_get_width(area), gtk_widget_get_height(area), w.at[2], w.at[3], {0, 0, 0, 1}, {w.at[0], w.at[1]})
	if w.egl_surface != egl.NO_SURFACE do egl.SwapBuffers(g_wl.dpy, w.egl_surface)
	g_wl.flush(g_wl.display)
}

// Asks for the compositor's next frame; with the surface's next commit.
@(private = "file")
direct_await :: proc(h: ^Canvas_State) {
	w := (^Gl_Canvas)(h.extra).wl
	w.frame = g_wl.marshal(w.surface, WL_SURFACE_FRAME, g_wl.callback_iface, g_wl.version(w.surface), 0, 0, 0, 0, 0)
	g_wl.add_listener(w.frame, &g_direct_frame_listener, h)
}

@(private = "file")
Wl_Callback_Listener :: struct { done: proc "c" (data, callback: rawptr, ms: u32) }

@(private = "file")
g_direct_frame_listener := Wl_Callback_Listener{
	done = proc "c" (data, callback: rawptr, ms: u32) {
		h := (^Canvas_State)(data)
		context = h.ctx
		w := (^Gl_Canvas)(h.extra).wl
		g_wl.destroy(callback)
		w.frame = nil
		if !w.wanted do return
		if canvas_frame_due(h, f64(ms) / 1000) {
			wl_gl_render(h)
			return
		}
		direct_await(h) // not its turn: the next one, without a new picture
		wl_request(w.surface, WL_SURFACE_COMMIT)
		g_wl.flush(g_wl.display)
	},
}

// A redraw that is due. Without a surface yet, the paint that makes it draws.
wl_gl_render :: proc(h: ^Canvas_State) {
	w := (^Gl_Canvas)(h.extra).wl
	if w.surface == nil do return
	direct_place(h, (^GtkWidget)(h.view))
	direct_frame(h)
}

} // when NV_GTK == 4
