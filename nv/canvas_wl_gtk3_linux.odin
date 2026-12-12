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

import "core:dynlib"
import "core:log"

import gl "vendor:OpenGL"
import egl "vendor:egl"

_ :: dynlib // GTK 3 only
_ :: log
_ :: gl

// A canvas's subsurface; its surfaces exist while the area is mapped.
Wl_Gl :: struct {
	surface, subsurface, egl_window: rawptr,
	egl_surface:     egl.Surface,
	parent:          rawptr, // the toplevel's wl_surface it lies under
	x, y, w, h, scale: i32,
	bg:              Color,  // the window's background: what a transparent pixel would show
	gone:            bool,   // disposed: a draw while the area still shows makes nothing again
}

when NV_GTK == 3 {

foreign import wl_gdk3 "system:gdk-3"
foreign import wl_gtk3 "system:gtk-3"
foreign import wl_cairo "system:cairo"

GdkRGBA_Wl :: struct { r, g, b, a: f64 }

@(default_calling_convention = "c")
foreign wl_gdk3 {
	gdk_wayland_display_get_wl_display    :: proc(d: rawptr) -> rawptr ---
	gdk_wayland_display_get_wl_compositor :: proc(d: rawptr) -> rawptr ---
	gdk_wayland_window_get_wl_surface     :: proc(w: rawptr) -> rawptr ---
	@(link_name = "gdk_window_set_opaque_region") wl_gdk_set_opaque_region :: proc(w: rawptr, region: rawptr) ---
}

@(default_calling_convention = "c")
foreign wl_gtk3 {
	@(link_name = "gtk_widget_get_toplevel")           wl_gtk_toplevel  :: proc(w: ^GtkWidget) -> ^GtkWidget ---
	@(link_name = "gtk_widget_get_window")             wl_gtk_window    :: proc(w: ^GtkWidget) -> rawptr ---
	@(link_name = "gtk_widget_get_scale_factor")       wl_gtk_scale     :: proc(w: ^GtkWidget) -> i32 ---
	@(link_name = "gtk_widget_translate_coordinates")  wl_gtk_translate :: proc(src, dest: ^GtkWidget, x, y: i32, dx, dy: ^i32) -> gboolean ---
	@(link_name = "gtk_widget_get_style_context")      wl_gtk_style     :: proc(w: ^GtkWidget) -> rawptr ---
	@(link_name = "gtk_style_context_get_background_color") wl_gtk_style_bg :: proc(ctx: rawptr, state: u32, color: ^GdkRGBA_Wl) ---
}

@(default_calling_convention = "c")
foreign wl_cairo {
	@(link_name = "cairo_set_operator") wl_cairo_set_operator :: proc(cr: ^cairo_t, op: i32) ---
}

// libwayland-client's and -egl's entry points, the interfaces, and the globals bound once.
// wl_proxy_marshal_flags is variadic: Linux's arm64 and x86-64 calling conventions pass the
// integer and pointer arguments of a variadic call as a fixed one's, so it is called with four.
@(private = "file")
Wl_Lib :: struct {
	marshal:         proc "c" (p: rawptr, opcode: u32, iface: rawptr, version, flags: u32, a0, a1, a2, a3: uintptr) -> rawptr,
	version:         proc "c" (p: rawptr) -> u32,
	add_listener:    proc "c" (p: rawptr, impl: rawptr, data: rawptr) -> i32,
	set_queue:       proc "c" (p, q: rawptr),
	destroy:         proc "c" (p: rawptr),
	create_wrapper:  proc "c" (p: rawptr) -> rawptr,
	wrapper_destroy: proc "c" (p: rawptr),
	create_queue:    proc "c" (d: rawptr) -> rawptr,
	queue_destroy:   proc "c" (q: rawptr),
	roundtrip_queue: proc "c" (d, q: rawptr) -> i32,
	flush:           proc "c" (d: rawptr) -> i32,
	egl_create:      proc "c" (surface: rawptr, w, h: i32) -> rawptr,
	egl_resize:      proc "c" (win: rawptr, w, h, dx, dy: i32),
	egl_destroy:     proc "c" (win: rawptr),
	surface_iface, subsurface_iface, region_iface, registry_iface, subcompositor_iface: rawptr,
	display, compositor, subcompositor: rawptr,
	dpy:             egl.Display,
	config:          egl.Config,
	state:           enum {Untried, Ready, Failed},
	ctx:             egl.Context, // every canvas's, made at the first one's first frame
	canvases:        int,         // not yet disposed; the last one takes ctx and vg along
	vg:              Gl_Vg,       // ctx's nanovg state, as long as ctx
	vg_failed:       bool,
}

@(private = "file") g_wl: Wl_Lib

// wl_surface / wl_subsurface / wl_compositor / wl_region request opcodes.
@(private = "file") WL_SURFACE_DESTROY :: 0
@(private = "file") WL_SURFACE_SET_INPUT_REGION :: 5
@(private = "file") WL_SURFACE_SET_BUFFER_SCALE :: 8
@(private = "file") WL_SUBSURFACE_DESTROY :: 0
@(private = "file") WL_SUBSURFACE_SET_POSITION :: 1
@(private = "file") WL_SUBSURFACE_PLACE_BELOW :: 3
@(private = "file") WL_SUBSURFACE_SET_DESYNC :: 5
@(private = "file") WL_MARSHAL_FLAG_DESTROY :: 1

@(private = "file")
Wl_Registry_Listener :: struct {
	global:        proc "c" (data, registry: rawptr, name: u32, iface: cstring, version: u32),
	global_remove: proc "c" (data, registry: rawptr, name: u32),
}

@(private = "file")
g_wl_registry_listener := Wl_Registry_Listener{
	global = proc "c" (_, registry: rawptr, name: u32, iface: cstring, _: u32) {
		if iface != "wl_subcompositor" || g_wl.subcompositor != nil do return
		// bind: name, the interface's name (its first field), version, the new id.
		g_wl.subcompositor = g_wl.marshal(registry, 0, g_wl.subcompositor_iface, 1, 0,
			uintptr(name), uintptr((^rawptr)(g_wl.subcompositor_iface)^), 1, 0)
	},
	global_remove = proc "c" (_, _: rawptr, _: u32) {},
}

// Whether the subsurface path is usable: opened, the globals bound and EGL initialized, once.
@(private = "file")
wl_ready :: proc() -> bool {
	if g_wl.state != .Untried do return g_wl.state == .Ready
	g_wl.state = .Failed
	if !gx_is_wayland() do return false
	why := wl_open()
	if why != "" {
		log.warnf("GPU canvases use GtkGLArea: %s", why)
		return false
	}
	g_wl.state = .Ready
	return true
}

@(private = "file")
wl_open :: proc() -> string {
	client, ok1 := dynlib.load_library("libwayland-client.so.0")
	wegl, ok2 := dynlib.load_library("libwayland-egl.so.1")
	if !ok1 || !ok2 do return "no libwayland-client / libwayland-egl"
	sym :: proc(lib: dynlib.Library, name: string, missing: ^bool) -> rawptr {
		p, found := dynlib.symbol_address(lib, name)
		if !found do missing^ = true
		return p
	}
	m := false
	g_wl.marshal = auto_cast sym(client, "wl_proxy_marshal_flags", &m)
	g_wl.version = auto_cast sym(client, "wl_proxy_get_version", &m)
	g_wl.add_listener = auto_cast sym(client, "wl_proxy_add_listener", &m)
	g_wl.set_queue = auto_cast sym(client, "wl_proxy_set_queue", &m)
	g_wl.destroy = auto_cast sym(client, "wl_proxy_destroy", &m)
	g_wl.create_wrapper = auto_cast sym(client, "wl_proxy_create_wrapper", &m)
	g_wl.wrapper_destroy = auto_cast sym(client, "wl_proxy_wrapper_destroy", &m)
	g_wl.create_queue = auto_cast sym(client, "wl_display_create_queue", &m)
	g_wl.queue_destroy = auto_cast sym(client, "wl_event_queue_destroy", &m)
	g_wl.roundtrip_queue = auto_cast sym(client, "wl_display_roundtrip_queue", &m)
	g_wl.flush = auto_cast sym(client, "wl_display_flush", &m)
	g_wl.surface_iface = sym(client, "wl_surface_interface", &m)
	g_wl.subsurface_iface = sym(client, "wl_subsurface_interface", &m)
	g_wl.region_iface = sym(client, "wl_region_interface", &m)
	g_wl.registry_iface = sym(client, "wl_registry_interface", &m)
	g_wl.subcompositor_iface = sym(client, "wl_subcompositor_interface", &m)
	g_wl.egl_create = auto_cast sym(wegl, "wl_egl_window_create", &m)
	g_wl.egl_resize = auto_cast sym(wegl, "wl_egl_window_resize", &m)
	g_wl.egl_destroy = auto_cast sym(wegl, "wl_egl_window_destroy", &m)
	if m do return "libwayland-client / -egl lack a symbol"

	gd := gdk_display_get_default()
	g_wl.display = gdk_wayland_display_get_wl_display(gd)
	g_wl.compositor = gdk_wayland_display_get_wl_compositor(gd)
	if g_wl.display == nil || g_wl.compositor == nil do return "no Wayland display"
	if g_wl.version(g_wl.compositor) < 3 do return "wl_compositor older than version 3"

	// wl_subcompositor isn't GDK 3's to give: a registry of our own on a queue of our own, so the
	// roundtrip dispatches none of GDK's events.
	queue := g_wl.create_queue(g_wl.display)
	wrapper := g_wl.create_wrapper(g_wl.display)
	g_wl.set_queue(wrapper, queue)
	registry := g_wl.marshal(wrapper, 1, g_wl.registry_iface, g_wl.version(wrapper), 0, 0, 0, 0, 0) // get_registry
	g_wl.add_listener(registry, &g_wl_registry_listener, nil)
	g_wl.roundtrip_queue(g_wl.display, queue)
	if g_wl.subcompositor != nil do g_wl.set_queue(g_wl.subcompositor, nil)
	g_wl.destroy(registry)
	g_wl.wrapper_destroy(wrapper)
	g_wl.queue_destroy(queue)
	if g_wl.subcompositor == nil do return "no wl_subcompositor"

	g_wl.dpy = egl.GetDisplay(egl.NativeDisplayType(g_wl.display))
	if g_wl.dpy == egl.NO_DISPLAY || !egl.Initialize(g_wl.dpy, nil, nil) do return "no EGL display"
	if !egl.BindAPI(egl.OPENGL_ES_API) do return "no EGL GLES API"
	attrs := [?]i32{
		egl.SURFACE_TYPE, egl.WINDOW_BIT, egl.RENDERABLE_TYPE, egl.OPENGL_ES3_BIT,
		egl.RED_SIZE, 8, egl.GREEN_SIZE, 8, egl.BLUE_SIZE, 8, egl.STENCIL_SIZE, 8, egl.NONE,
	}
	n: i32
	if !egl.ChooseConfig(g_wl.dpy, &attrs[0], ([^]egl.Config)(&g_wl.config), 1, &n) || n < 1 do return "no EGL GLES 3 config"
	return ""
}

wl_gl_active :: proc() -> bool { return wl_ready() }

wl_gl_init :: proc(h: ^Canvas_State) -> bool {
	if !wl_ready() do return false
	c := (^Gl_Canvas)(h.extra)
	c.wl = scope_new_in(Wl_Gl)
	c.direct = true
	g_wl.canvases += 1
	area := gtk_drawing_area_new()
	gtk_widget_show(area)
	gtk_widget_set_hexpand(area, true)
	gtk_widget_set_vexpand(area, true)
	g_signal_connect(area, "draw", rawptr(on_wl_draw), h)
	g_signal_connect(area, "unmap", rawptr(on_wl_unmap), h)
	if h.canvas.on_pointer == nil && h.canvas.on_scroll == nil && h.canvas.on_key == nil {
		gx_widget_set_can_target(area, false)
	} else {
		canvas_add_controllers(h, area)
	}
	g_object_ref_sink(area)
	scope_on_dispose(gl_canvas_dispose, h)
	h.root = View(area)
	h.view = area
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
	if (^Gl_Canvas)(h.extra).wl.gone do return false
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
	gwin := wl_gtk_window(top)
	if gwin == nil do return false
	parent := gdk_wayland_window_get_wl_surface(gwin)
	x, y: i32
	if parent == nil || !wl_gtk_translate(area, top, 0, 0, &x, &y) do return false
	aw, ah := gtk_widget_get_allocated_width(area), gtk_widget_get_allocated_height(area)
	if aw <= 0 || ah <= 0 do return false
	s := max(1, wl_gtk_scale(area))
	rgba: GdkRGBA_Wl
	wl_gtk_style_bg(wl_gtk_style(top), 0, &rgba)
	w.bg = {f32(rgba.r), f32(rgba.g), f32(rgba.b), 1}

	if w.surface != nil && w.parent != parent do wl_drop_surfaces(w)
	fresh := w.surface == nil
	if fresh {
		wl_watch_toplevel(top)
		cv := g_wl.version(g_wl.compositor)
		w.surface = g_wl.marshal(g_wl.compositor, 0, g_wl.surface_iface, cv, 0, 0, 0, 0, 0) // create_surface
		region := g_wl.marshal(g_wl.compositor, 1, g_wl.region_iface, cv, 0, 0, 0, 0, 0)    // create_region: empty
		g_wl.marshal(w.surface, WL_SURFACE_SET_INPUT_REGION, nil, cv, 0, uintptr(region), 0, 0, 0)
		g_wl.marshal(region, 0, nil, cv, WL_MARSHAL_FLAG_DESTROY, 0, 0, 0, 0)
		sv := g_wl.version(g_wl.subcompositor)
		w.subsurface = g_wl.marshal(g_wl.subcompositor, 1, g_wl.subsurface_iface, sv, 0, 0, uintptr(w.surface), uintptr(parent), 0)
		g_wl.marshal(w.subsurface, WL_SUBSURFACE_PLACE_BELOW, nil, sv, 0, uintptr(parent), 0, 0, 0)
		g_wl.marshal(w.subsurface, WL_SUBSURFACE_SET_DESYNC, nil, sv, 0, 0, 0, 0, 0)
		w.parent = parent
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
	if w.egl_window == nil {
		w.egl_window = g_wl.egl_create(w.surface, aw * s, ah * s)
		w.egl_surface = egl.CreateWindowSurface(g_wl.dpy, g_wl.config, egl.NativeWindowType(w.egl_window), nil)
		if g_wl.ctx == egl.NO_CONTEXT {
			attrs := [?]i32{egl.CONTEXT_CLIENT_VERSION, 3, egl.NONE}
			g_wl.ctx = egl.CreateContext(g_wl.dpy, g_wl.config, egl.NO_CONTEXT, &attrs[0])
		}
		if w.egl_surface == egl.NO_SURFACE || g_wl.ctx == egl.NO_CONTEXT {
			gl_warn_once("nv: no EGL GLES 3 surface or context for a GPU canvas; it stays empty")
			return false
		}
		egl.MakeCurrent(g_wl.dpy, w.egl_surface, w.egl_surface, g_wl.ctx)
		egl.SwapInterval(g_wl.dpy, 0) // paced by the frame clock: a swap never waits for the compositor
		if c.vg == nil {
			if g_wl.vg.vg == nil && !g_wl.vg_failed {
				gl_load()
				gl_vg_make(&g_wl.vg, {.ANTI_ALIAS, .GLES})
				g_wl.vg_failed = g_wl.vg.vg == nil
			}
			gl_attach(c, &g_wl.vg)
		}
	} else {
		g_wl.egl_resize(w.egl_window, aw * s, ah * s, 0, 0)
	}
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
		g_signal_connect_data(top, sig, rawptr(on_wl_top_changed), nil, nil, 1) // G_CONNECT_AFTER
	}
	on_wl_top_changed(top)
}

@(private = "file")
on_wl_top_changed :: proc "c" (top: ^GtkWidget) {
	if gwin := wl_gtk_window(top); gwin != nil do wl_gdk_set_opaque_region(gwin, nil)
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

// The surfaces go (unmapped, or another parent); the context and its nanovg state stay.
@(private = "file")
wl_drop_surfaces :: proc(w: ^Wl_Gl) {
	if w.surface == nil do return
	egl.MakeCurrent(g_wl.dpy, egl.NO_SURFACE, egl.NO_SURFACE, egl.NO_CONTEXT)
	if w.egl_surface != egl.NO_SURFACE do egl.DestroySurface(g_wl.dpy, w.egl_surface)
	if w.egl_window != nil do g_wl.egl_destroy(w.egl_window)
	g_wl.marshal(w.subsurface, WL_SUBSURFACE_DESTROY, nil, g_wl.version(w.subsurface), WL_MARSHAL_FLAG_DESTROY, 0, 0, 0, 0)
	g_wl.marshal(w.surface, WL_SURFACE_DESTROY, nil, g_wl.version(w.surface), WL_MARSHAL_FLAG_DESTROY, 0, 0, 0, 0)
	g_wl.flush(g_wl.display)
	w.surface, w.subsurface, w.egl_window, w.egl_surface, w.parent = nil, nil, nil, egl.NO_SURFACE, nil
	w.w, w.h = 0, 0
}

wl_gl_dispose :: proc(h: ^Canvas_State) {
	c := (^Gl_Canvas)(h.extra)
	w := c.wl
	if w == nil do return
	w.gone = true
	g_wl.canvases -= 1
	if c.g != nil do gl_release(c, later = true) // at another canvas's next frame, or just below
	if g_wl.canvases == 0 && g_wl.ctx != egl.NO_CONTEXT {
		// nanovg's GL objects go in the context, with the surface, else surfaceless. Without
		// surfaceless support none is current (DestroyContext frees them).
		if !egl.MakeCurrent(g_wl.dpy, w.egl_surface, w.egl_surface, g_wl.ctx) {
			egl.MakeCurrent(g_wl.dpy, egl.NO_SURFACE, egl.NO_SURFACE, egl.NO_CONTEXT)
		}
		gl_vg_destroy(&g_wl.vg)
		wl_drop_surfaces(w)
		egl.DestroyContext(g_wl.dpy, g_wl.ctx)
		g_wl.ctx = egl.NO_CONTEXT
		g_wl.vg_failed = false
	} else {
		wl_drop_surfaces(w)
	}
}

} else {

wl_gl_active :: proc() -> bool { return false }
wl_gl_init :: proc(_: ^Canvas_State) -> bool { return false }
wl_gl_render :: proc(_: ^Canvas_State) {}
wl_gl_dispose :: proc(_: ^Canvas_State) {}

} // when NV_GTK == 3
