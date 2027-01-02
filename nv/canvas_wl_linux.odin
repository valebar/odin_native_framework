#+build linux:default
#+private
package nv

// GPU canvases on a wl_subsurface of their own under the window: what GTK 3's
// (canvas_wl_gtk3_linux.odin) and GTK 4's (canvas_wl_gtk4_linux.odin) share, libwayland's entry
// points, the compositor's globals, and EGL. Every canvas draws with one EGL context and one
// nanovg context (its fonts, atlas and shaders once).

import "core:c"
import "core:dynlib"
import "core:log"

import egl "vendor:egl"

when NV_GTK == 3 {
	foreign import wl_gdk "system:gdk-3"
} else {
	foreign import wl_gdk "system:gtk-4"
}

@(default_calling_convention = "c")
foreign wl_gdk {
	gdk_wayland_display_get_wl_display    :: proc(d: rawptr) -> rawptr ---
	gdk_wayland_display_get_wl_compositor :: proc(d: rawptr) -> rawptr ---
}

// Also for GTK 3's pointer: Wayland reports its and a touchpad's deltas differently from X11.
gx_is_wayland :: proc "contextless" () -> bool {
	d := gdk_display_get_default()
	return d != nil && g_type_name_from_instance(d) == "GdkWaylandDisplay"
}

// wp_viewporter (viewporter.xml, stable): libwayland has only the core protocol's interfaces.
@(private = "file")
Wl_Message :: struct { name, signature: cstring, types: [^]rawptr }
@(private = "file")
Wl_Interface :: struct {
	name:         cstring,
	version:      c.int,
	method_count: c.int,
	methods:      [^]Wl_Message,
	event_count:  c.int,
	events:       [^]Wl_Message,
}
@(private = "file") wl_no_types: [4]rawptr           // plain arguments
@(private = "file") wl_get_viewport_types: [2]rawptr // set before the bind
@(private = "file") wl_viewport_methods := [?]Wl_Message{
	{"destroy", "", &wl_no_types[0]},
	{"set_source", "ffff", &wl_no_types[0]},
	{"set_destination", "ii", &wl_no_types[0]},
}
@(private = "file") wl_viewporter_methods := [?]Wl_Message{
	{"destroy", "", &wl_no_types[0]},
	{"get_viewport", "no", &wl_get_viewport_types[0]},
}
wl_viewport_iface := Wl_Interface{"wp_viewport", 1, len(wl_viewport_methods), &wl_viewport_methods[0], 0, nil}
@(private = "file") wl_viewporter_iface := Wl_Interface{"wp_viewporter", 1, len(wl_viewporter_methods), &wl_viewporter_methods[0], 0, nil}

// A canvas's subsurface; its surfaces exist while the area is mapped.
Wl_Gl :: struct {
	surface, subsurface, egl_window: rawptr,
	egl_surface:     egl.Surface,
	parent:          rawptr, // the toplevel's wl_surface it lies under
	x, y, w, h:      i32,
	// GTK 3 only (canvas_wl_gtk3_linux.odin):
	scale:           i32,
	bg:              Color,  // the window's background: what a transparent pixel would show
	// GTK 4 only (canvas_wl_gtk4_linux.odin):
	viewport:        rawptr, // its size in the window, apart from its pixels
	frame:           rawptr, // the wl_callback for the next frame, until the compositor wants one
	wanted:          bool,   // a redraw waits for it
	clock:           rawptr, // the GdkFrameClock watched for moves, while mapped
	size:            [2]i32, // pixels
	at:              [4]i32, // of them the canvas's own: GL's viewport
}

// libwayland-client's and -egl's entry points, the interfaces, and the globals bound once.
// wl_proxy_marshal_flags is variadic: Linux's arm64 and x86-64 calling conventions pass the
// integer and pointer arguments of a variadic call as a fixed one's, so it is called with four.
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
	surface_iface, subsurface_iface, region_iface, registry_iface, subcompositor_iface, callback_iface: rawptr,
	display, compositor, subcompositor: rawptr,
	viewporter:      rawptr, // wp_viewporter, nil when the compositor has none
	dpy:             egl.Display,
	config:          egl.Config,
	state:           enum {Untried, Ready, Failed},
	ctx:             egl.Context, // every canvas's, made at the first one's first frame
	canvases:        int,         // not yet disposed; the last one takes ctx and vg along
	vg:              Gl_Vg,       // ctx's nanovg state, as long as ctx
	vg_failed:       bool,
}

g_wl: Wl_Lib

// Request opcodes.
WL_COMPOSITOR_CREATE_SURFACE :: 0
WL_COMPOSITOR_CREATE_REGION :: 1
WL_REGION_DESTROY :: 0
WL_REGION_ADD :: 1
WL_SURFACE_DESTROY :: 0
WL_SURFACE_FRAME :: 3
WL_SURFACE_SET_OPAQUE_REGION :: 4
WL_SURFACE_SET_INPUT_REGION :: 5
WL_SURFACE_COMMIT :: 6
WL_SURFACE_SET_BUFFER_SCALE :: 8
WL_SUBCOMPOSITOR_GET_SUBSURFACE :: 1
WL_SUBSURFACE_DESTROY :: 0
WL_SUBSURFACE_SET_POSITION :: 1
WL_SUBSURFACE_PLACE_BELOW :: 3
WL_SUBSURFACE_SET_DESYNC :: 5
WP_VIEWPORTER_GET_VIEWPORT :: 1
WP_VIEWPORT_DESTROY :: 0
WP_VIEWPORT_SET_DESTINATION :: 2
WL_MARSHAL_FLAG_DESTROY :: 1

Wl_Registry_Listener :: struct {
	global:        proc "c" (data, registry: rawptr, name: u32, iface: cstring, version: u32),
	global_remove: proc "c" (data, registry: rawptr, name: u32),
}

g_wl_registry_listener := Wl_Registry_Listener{
	global = proc "c" (_, registry: rawptr, name: u32, iface: cstring, _: u32) {
		// bind: name, the interface's name (its first field), version, the new id.
		if iface == "wl_subcompositor" && g_wl.subcompositor == nil {
			g_wl.subcompositor = g_wl.marshal(registry, 0, g_wl.subcompositor_iface, 1, 0,
				uintptr(name), uintptr((^rawptr)(g_wl.subcompositor_iface)^), 1, 0)
		} else if iface == "wp_viewporter" && g_wl.viewporter == nil {
			wl_get_viewport_types = {&wl_viewport_iface, g_wl.surface_iface}
			g_wl.viewporter = g_wl.marshal(registry, 0, &wl_viewporter_iface, 1, 0,
				uintptr(name), uintptr(rawptr(wl_viewporter_iface.name)), 1, 0)
		}
	},
	global_remove = proc "c" (_, _: rawptr, _: u32) {},
}

// Whether the subsurface path is usable: opened, the globals bound and EGL initialized, once.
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
	g_wl.callback_iface = sym(client, "wl_callback_interface", &m)
	g_wl.egl_create = auto_cast sym(wegl, "wl_egl_window_create", &m)
	g_wl.egl_resize = auto_cast sym(wegl, "wl_egl_window_resize", &m)
	g_wl.egl_destroy = auto_cast sym(wegl, "wl_egl_window_destroy", &m)
	if m do return "libwayland-client / -egl lack a symbol"

	gd := gdk_display_get_default()
	g_wl.display = gdk_wayland_display_get_wl_display(gd)
	g_wl.compositor = gdk_wayland_display_get_wl_compositor(gd)
	if g_wl.display == nil || g_wl.compositor == nil do return "no Wayland display"
	if g_wl.version(g_wl.compositor) < 3 do return "wl_compositor older than version 3"

	// Neither global is GDK's to give: a registry of our own on a queue of our own, so the
	// roundtrip dispatches none of GDK's events.
	queue := g_wl.create_queue(g_wl.display)
	wrapper := g_wl.create_wrapper(g_wl.display)
	g_wl.set_queue(wrapper, queue)
	registry := g_wl.marshal(wrapper, 1, g_wl.registry_iface, g_wl.version(wrapper), 0, 0, 0, 0, 0) // get_registry
	g_wl.add_listener(registry, &g_wl_registry_listener, nil)
	g_wl.roundtrip_queue(g_wl.display, queue)
	if g_wl.subcompositor != nil do g_wl.set_queue(g_wl.subcompositor, nil)
	if g_wl.viewporter != nil do g_wl.set_queue(g_wl.viewporter, nil)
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
	// Without alpha where there is such a config: what the app writes to it can't let the desktop through.
	configs: [64]egl.Config
	n: i32
	if !egl.ChooseConfig(g_wl.dpy, &attrs[0], &configs[0], len(configs), &n) || n < 1 do return "no EGL GLES 3 config"
	g_wl.config = configs[0]
	for c in configs[:n] {
		red, alpha: i32
		egl.GetConfigAttrib(g_wl.dpy, c, egl.RED_SIZE, &red)
		egl.GetConfigAttrib(g_wl.dpy, c, egl.ALPHA_SIZE, &alpha)
		if red == 8 && alpha == 0 {
			g_wl.config = c
			break
		}
	}
	return ""
}

// Makes `area` h's widget, drawn in a subsurface of its own; wl_gl_dispose undoes it.
wl_canvas_adopt :: proc(h: ^Canvas_State, area: ^GtkWidget, dispose: proc(data: rawptr)) {
	c := (^Gl_Canvas)(h.extra)
	c.wl = scope_new_in(Wl_Gl)
	c.direct = true
	g_wl.canvases += 1
	canvas_adopt(h, area, dispose)
}

// A request that makes no object.
wl_request :: proc(p: rawptr, opcode: u32, a0: uintptr = 0, a1: uintptr = 0, a2: uintptr = 0, a3: uintptr = 0, flags: u32 = 0) {
	g_wl.marshal(p, opcode, nil, g_wl.version(p), flags, a0, a1, a2, a3)
}

// A surface that takes no input, under `parent`, showing its frames without waiting for parent's.
wl_make_surface :: proc(w: ^Wl_Gl, parent: rawptr) {
	cv := g_wl.version(g_wl.compositor)
	w.surface = g_wl.marshal(g_wl.compositor, WL_COMPOSITOR_CREATE_SURFACE, g_wl.surface_iface, cv, 0, 0, 0, 0, 0)
	region := g_wl.marshal(g_wl.compositor, WL_COMPOSITOR_CREATE_REGION, g_wl.region_iface, cv, 0, 0, 0, 0, 0) // empty
	wl_request(w.surface, WL_SURFACE_SET_INPUT_REGION, uintptr(region))
	wl_request(region, WL_REGION_DESTROY, flags = WL_MARSHAL_FLAG_DESTROY)
	sv := g_wl.version(g_wl.subcompositor)
	w.subsurface = g_wl.marshal(g_wl.subcompositor, WL_SUBCOMPOSITOR_GET_SUBSURFACE, g_wl.subsurface_iface, sv, 0, 0, uintptr(w.surface), uintptr(parent), 0)
	wl_request(w.subsurface, WL_SUBSURFACE_PLACE_BELOW, uintptr(parent))
	wl_request(w.subsurface, WL_SUBSURFACE_SET_DESYNC)
	w.parent = parent
}

// The EGL window of c's subsurface, w × h pixels; the first one makes the context and nanovg's
// state. True: its surface is current.
wl_target :: proc(c: ^Gl_Canvas, w, h: i32) -> bool {
	wl := c.wl
	fresh := wl.egl_window == nil
	if fresh {
		wl.egl_window = g_wl.egl_create(wl.surface, w, h)
		wl.egl_surface = egl.CreateWindowSurface(g_wl.dpy, g_wl.config, egl.NativeWindowType(wl.egl_window), nil)
		if g_wl.ctx == egl.NO_CONTEXT {
			egl.BindAPI(egl.OPENGL_ES_API) // GDK binds desktop GL when it makes a context of that
			attrs := [?]i32{egl.CONTEXT_CLIENT_VERSION, 3, egl.NONE}
			g_wl.ctx = egl.CreateContext(g_wl.dpy, g_wl.config, egl.NO_CONTEXT, &attrs[0])
		}
	} else {
		g_wl.egl_resize(wl.egl_window, w, h, 0, 0)
	}
	if wl.egl_surface == egl.NO_SURFACE || g_wl.ctx == egl.NO_CONTEXT {
		gl_warn_once("nv: no EGL GLES 3 surface or context for a GPU canvas; it stays empty")
		return false
	}
	if !egl.MakeCurrent(g_wl.dpy, wl.egl_surface, wl.egl_surface, g_wl.ctx) do return false
	if fresh do egl.SwapInterval(g_wl.dpy, 0) // paced by the frame clock: a swap never waits for the compositor
	if c.vg == nil {
		if g_wl.vg.vg == nil && !g_wl.vg_failed {
			gl_load()
			gl_vg_make(&g_wl.vg, {.ANTI_ALIAS, .GLES})
			g_wl.vg_failed = g_wl.vg.vg == nil
		}
		gl_attach(c, &g_wl.vg)
	}
	return true
}

// A redraw the app asks for: when the compositor wants the next frame, where one is awaited
// (GTK 4), else at the frame clock's next tick.
wl_gl_redraw :: proc(h: ^Canvas_State) {
	w := (^Gl_Canvas)(h.extra).wl
	if w.frame != nil do w.wanted = true
	else do canvas_request_tick(h)
}

// The surfaces go (unmapped, or another parent); the context and its nanovg state stay.
wl_drop_surfaces :: proc(w: ^Wl_Gl) {
	if w.surface == nil do return
	// Only ours: a context GDK made current stays so.
	if g_wl.ctx != egl.NO_CONTEXT && egl.GetCurrentContext() == g_wl.ctx {
		egl.MakeCurrent(g_wl.dpy, egl.NO_SURFACE, egl.NO_SURFACE, egl.NO_CONTEXT)
	}
	if w.frame != nil do g_wl.destroy(w.frame)
	if w.viewport != nil do wl_request(w.viewport, WP_VIEWPORT_DESTROY, flags = WL_MARSHAL_FLAG_DESTROY)
	w.frame, w.viewport, w.wanted = nil, nil, false
	if w.egl_surface != egl.NO_SURFACE do egl.DestroySurface(g_wl.dpy, w.egl_surface)
	if w.egl_window != nil do g_wl.egl_destroy(w.egl_window)
	wl_request(w.subsurface, WL_SUBSURFACE_DESTROY, flags = WL_MARSHAL_FLAG_DESTROY)
	wl_request(w.surface, WL_SURFACE_DESTROY, flags = WL_MARSHAL_FLAG_DESTROY)
	g_wl.flush(g_wl.display)
	w.surface, w.subsurface, w.egl_window, w.egl_surface, w.parent = nil, nil, nil, egl.NO_SURFACE, nil
	w.w, w.h = 0, 0
}

wl_gl_dispose :: proc(h: ^Canvas_State) {
	c := (^Gl_Canvas)(h.extra)
	w := c.wl
	if w == nil do return
	g_signal_handlers_disconnect_matched(h.view, G_SIGNAL_MATCH_DATA, 0, 0, nil, nil, h) // GTK may still show the widget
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
