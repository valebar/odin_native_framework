#+build linux:default
#+private
package nv

// Linux GPU canvas (Canvas.gpu): a GtkGLArea drawn with OpenGL through nanovg (vendor:nanovg on
// nanovg_gl/, nv's copy of its GL3 backend that also runs on OpenGL ES 3), so a canvas that
// repaints often (a live chart) costs the GPU instead of a cairo raster of the whole widget per
// frame. The Painter calls map one to one onto nanovg paths;
// text uses fontstash with the bytes of the loaded fonts (font_linux.odin keeps them), and
// without a font the face fontconfig matches for sans-serif. A canvas that takes no pointer or
// wheel is not a pointer target, so an overlaid chart lets the page under it scroll and tap.
// Every GL area has its own context: its nanovg context is made at realize and goes at
// unrealize, with the fonts and images it uploaded. GTK 3's Wayland subsurfaces
// (canvas_wl_gtk3_linux.odin) share one EGL context and one nanovg context. The area takes desktop GL (3.2 core) or GLES
// (3.0), whichever GDK makes: embedded GPUs such as the AM62's PowerVR have only GLES, and GDK
// prefers it on some desktops too (GDK_DISABLE=gles-api turns it off). GTK 3 makes GLES only when
// GDK_GL=gles is in the environment at startup (a process-wide choice: its area's use-es setting
// is not read), and on X11 its contexts are GLX ones, whose entry points come from
// glXGetProcAddressARB. Without either (or with a legacy GL context, or shaders the driver
// rejects) the canvas stays empty and says so once on stderr.

import "core:dynlib"
import "core:encoding/endian"
import "core:log"
import "core:math"
import "core:os"
import "core:strings"

import gl "vendor:OpenGL"
import egl "vendor:egl"
import nvg "vendor:nanovg"
import nvgl "nanovg_gl"

_ :: dynlib // GTK 3 only

when NV_GTK == 3 {
	foreign import gtk_gl "system:gtk-3"
	foreign import gdk_gl "system:gdk-3"
} else {
	foreign import gtk_gl "system:gtk-4"
	foreign import gdk_gl "system:gtk-4"
}
foreign import fc_gl "system:fontconfig"

GDK_GL_API_GL   :: 1
GDK_GL_API_GLES :: 2

GdkGLContext :: struct {}

@(default_calling_convention = "c")
foreign gtk_gl {
	gtk_gl_area_new                  :: proc() -> ^GtkWidget ---
	gtk_gl_area_set_required_version :: proc(area: ^GtkWidget, major, minor: i32) ---
	gtk_gl_area_set_has_stencil_buffer :: proc(area: ^GtkWidget, has: gboolean) ---
	gtk_gl_area_make_current         :: proc(area: ^GtkWidget) ---
	gtk_gl_area_get_error            :: proc(area: ^GtkWidget) -> rawptr ---
	gtk_gl_area_get_context          :: proc(area: ^GtkWidget) -> ^GdkGLContext ---
}

@(default_calling_convention = "c")
foreign gdk_gl {
	gdk_gl_context_get_version       :: proc(ctx: ^GdkGLContext, major, minor: ^i32) ---
	gdk_gl_context_is_legacy         :: proc(ctx: ^GdkGLContext) -> gboolean ---
}

when NV_GTK == 3 {
	@(default_calling_convention = "c")
	foreign gtk_gl {
		gtk_gl_area_set_use_es :: proc(area: ^GtkWidget, use_es: gboolean) --- // 3.22
	}
} else {
	@(default_calling_convention = "c")
	foreign gtk_gl {
		gtk_gl_area_set_allowed_apis :: proc(area: ^GtkWidget, apis: u32) ---
		gtk_gl_area_get_api          :: proc(area: ^GtkWidget) -> u32 ---
	}
}

Fc_Pattern :: struct {}

@(default_calling_convention = "c")
foreign fc_gl {
	FcNameParse          :: proc(name: cstring) -> ^Fc_Pattern ---
	FcConfigSubstitute   :: proc(config: ^FcConfig, p: ^Fc_Pattern, kind: i32) -> i32 ---
	FcDefaultSubstitute  :: proc(p: ^Fc_Pattern) ---
	FcFontMatch          :: proc(config: ^FcConfig, p: ^Fc_Pattern, result: ^i32) -> ^Fc_Pattern ---
	FcPatternGetString   :: proc(p: ^Fc_Pattern, object: cstring, n: i32, s: ^cstring) -> i32 ---
	FcPatternDestroy     :: proc(p: ^Fc_Pattern) ---
}

// Per-canvas GL state (Canvas_State.extra for a gpu canvas); Painter.native points at it.
Gl_Canvas :: struct {
	using base: Linux_Canvas,
	g:          ^Gl_Vg,       // its GL context's nanovg state: &own, or the subsurfaces' shared one
	vg:         ^nvg.Context, // g.vg, nil until made
	own:        Gl_Vg,        // a GtkGLArea's (GDK makes a context per area)
	gen:        int,          // draws; an image of its own not drawn in the last one is deleted
	view:       [2]f32,       // this draw's size in points, its pixel ratio and framebuffer height
	ratio:      f32,
	fb_h:       i32,
	// stroke_trace's buffers, one per trace of the draw: the PowerVR draws at the frame's end, and a
	// buffer refilled in between lost the earlier traces' vertices.
	vbos:       [dynamic]u32,
	used:       int,
	target:     i32, // GTK 4: the texture the last render drew into (gl_retarget)
	scratch:    [2]u32, // gl_retarget's 1×1 texture and framebuffer, made at its first use
	wl:         ^Wl_Gl, // GTK 3 on Wayland: the subsurface it draws into (canvas_wl_gtk3_linux.odin), else nil
}

// A nanovg context in one GL context and what it uploaded: one font atlas, one copy of the shaders
// and fonts for every canvas drawing in it.
Gl_Vg :: struct {
	vg:          ^nvg.Context,
	fonts:       map[u64]int,    // fontstash ids of loaded fonts, by Font.id
	sys_fonts:   map[string]int, // and of fontconfig's faces, by "sans-serif:bold:italic"
	em:          map[int]f32,    // per fontstash id: its line height per em (fontstash sizes by line height)
	images:      map[Gl_Image_Key]Gl_Image, // the bitmaps drawn, per canvas
	gles:        bool,
	trace:       Gl_Trace,
	users:       int,           // canvases drawing with it
	dead_images: [dynamic]int,  // a disposed canvas's, deleted at the next frame (no context current then)
	dead_vbos:   [dynamic]u32,
	font_bytes:  [dynamic]^[]u8, // loaded Fonts' bytes fontstash reads (gl_font_bytes_put)
}

// stroke_trace's program (a position and the distance from the line in pixels), made at the first one.
Gl_Trace :: struct {
	tried:          bool,
	prog, vao:      u32,
	u_view:         i32,
	u_color:        i32,
	u_half:         i32,
}

// A bitmap's texture is its canvas's: it goes when that canvas stops drawing it.
Gl_Image_Key :: struct {
	owner: ^Gl_Canvas,
	surf:  rawptr, // its cairo surface, + 1 for nearest sampling
}

// A bitmap's texture: the bitmap's version and size it was uploaded with, the draw it was last in.
Gl_Image :: struct {
	id:      int,
	gen:     int,
	version: u64,
	w, h:    int,
}

@(private = "file") g_gl_loaded: bool
@(private = "file") g_gl_warned: bool

// The loaded fonts (font_linux.odin keeps their bytes in Font.extra), for the bold / italic face
// of a family that cairo's toy API would select by name.
g_gl_font_list: [dynamic]^Font

gl_canvas_init :: proc(h: ^Canvas_State) {
	h.extra = scope_new_in(Gl_Canvas)
	if wl_gl_init(h) do return
	area := gtk_gl_area_new()
	gx_show(area)
	gtk_widget_set_hexpand(area, true)
	gtk_widget_set_vexpand(area, true)
	when NV_GTK == 3 {
		// GDK_GL decides GL or GLES for the whole process; asking the area for what it will get
		// keeps its getters right. GL 3.2 core, or GLES 3.0 (nanovg_gl's uniform buffers).
		gles := gl_gdk_wants_gles()
		gtk_gl_area_set_use_es(area, gboolean(gles))
		gtk_gl_area_set_required_version(area, 3, gles ? 0 : 2)
	} else {
		gtk_gl_area_set_allowed_apis(area, GDK_GL_API_GL | GDK_GL_API_GLES)
		// GDK raises it to its own minimum per API: GL 3.2 core, GLES 3.0 (nanovg_gl's uniform buffer).
		gtk_gl_area_set_required_version(area, 3, 0)
	}
	gtk_gl_area_set_has_stencil_buffer(area, true)
	g_signal_connect(area, "realize", rawptr(on_gl_realize), h)
	g_signal_connect(area, "unrealize", rawptr(on_gl_unrealize), h)
	g_signal_connect(area, "render", rawptr(on_gl_render), h)
	if h.canvas.on_pointer == nil && h.canvas.on_scroll == nil && h.canvas.on_key == nil {
		gx_widget_set_can_target(area, false)
	} else {
		canvas_add_controllers(h, area)
	}
	g_object_ref_sink(area)
	scope_on_dispose(gl_canvas_dispose, h)
	h.root = View(area)
	h.view = area
}

gl_canvas_dispose :: proc(data: rawptr) {
	h := (^Canvas_State)(data)
	c := (^Gl_Canvas)(h.extra)
	if c.tick != 0 do gtk_widget_remove_tick_callback((^GtkWidget)(h.view), c.tick)
	canvas_release_gestures(c)
	wl_gl_dispose(h)
	g_object_unref(h.view) // an area still realized unrealizes as it goes (gl_release)
}

@(private = "file")
on_gl_realize :: proc "c" (area: ^GtkWidget, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	c := (^Gl_Canvas)(h.extra)
	gtk_gl_area_make_current(area)
	if gtk_gl_area_get_error(area) != nil {
		when NV_GTK == 3 {
			gl_warn_once("no OpenGL 3.2 or OpenGL ES 3.0 context for a GPU canvas; it stays empty (GTK 3 makes GLES only with GDK_GL=gles in the environment)")
		} else {
			gl_warn_once("no OpenGL 3.2 or OpenGL ES 3.0 context for a GPU canvas; it stays empty")
		}
		return
	}
	// Before the checks: GTK still emits render for an area realize gave up on without setting its
	// error, and on_gl_render clears through these. The same entry points on both APIs; the ones
	// GLES lacks stay nil and nanovg_gl calls none.
	gl_load()
	// No STENCIL_STROKES: three passes per stroke (only a translucent stroke over itself differs);
	// without them the AM62's PowerVR drew a recorder at 21 fps instead of 14.
	flags := nvgl.CreateFlags{.ANTI_ALIAS}
	glc := gtk_gl_area_get_context(area)
	when NV_GTK == 3 {
		es := strings.has_prefix(string(cstring(gl.GetString(gl.VERSION))), "OpenGL ES")
	} else {
		es := gtk_gl_area_get_api(area) == GDK_GL_API_GLES
	}
	if es {
		major, minor: i32
		gdk_gl_context_get_version(glc, &major, &minor)
		if major < 3 {
			gl_warn_once("a GPU canvas needs OpenGL ES 3.0 (the driver gave 2.x); it stays empty")
			return
		}
		flags += {.GLES}
	} else if gdk_gl_context_is_legacy(glc) {
		gl_warn_once("a GPU canvas needs an OpenGL 3.2 core context (the driver gave a legacy one); it stays empty")
		return
	}
	gl_vg_make(&c.own, flags)
	gl_attach(c, &c.own)
}

gl_load :: proc() {
	if g_gl_loaded do return
	gl.load_up_to(3, 3, gl_proc_address_loader())
	g_gl_loaded = true
}

// g's nanovg context, in the current GL context.
gl_vg_make :: proc(g: ^Gl_Vg, flags: nvgl.CreateFlags) {
	g.gles = .GLES in flags
	g.vg = nvgl.Create(flags)
	if g.vg == nil {
		gl_warn_once("nanovg's shaders didn't build for a GPU canvas (the log is above); it stays empty")
		return
	}
	g.vg.fs.callbackResize = gl_atlas_resized
}

// c draws with g's nanovg context from now on (none when it didn't build).
gl_attach :: proc(c: ^Gl_Canvas, g: ^Gl_Vg) {
	if c.g != nil || g.vg == nil do return
	c.g, c.vg = g, g.vg
	g.users += 1
}

// GTK 3 reads GDK_GL once, as GTK starts: "gles" among its comma-separated flags makes GLES.
@(private = "file")
gl_gdk_wants_gles :: proc() -> bool {
	for flag in strings.split(os.get_env("GDK_GL", context.temp_allocator), ",", context.temp_allocator) {
		if strings.trim_space(flag) == "gles" do return true
	}
	return false
}

// GL's entry points: eglGetProcAddress, except for GTK 3 on X11, whose contexts are GLX ones
// (glXGetProcAddressARB from libGL, opened at run time so nothing links against it).
@(private = "file") g_glx_get_proc: proc "c" (name: cstring) -> rawptr

@(private = "file")
gl_proc_address_loader :: proc() -> gl.Set_Proc_Address_Type {
	when NV_GTK == 3 {
		if d := gdk_display_get_default(); d != nil && g_type_name_from_instance(d) == "GdkX11Display" {
			if lib, ok := dynlib.load_library("libGL.so.1"); ok {
				if sym, found := dynlib.symbol_address(lib, "glXGetProcAddressARB"); found {
					g_glx_get_proc = auto_cast sym
					return proc(p: rawptr, name: cstring) { (^rawptr)(p)^ = g_glx_get_proc(name) }
				}
			}
		}
	}
	return egl.gl_set_proc_address
}

gl_warn_once :: proc(msg: string, loc := #caller_location) {
	if g_gl_warned do return
	g_gl_warned = true
	log.warn(msg, location = loc)
}

// vendor:nanovg's own resize callback uploads fontstash's textureData at the new size, but
// fontstash.ExpandAtlas calls it before growing the data: the upload reads past the old atlas
// and crashes. The new texture starts empty instead; ExpandAtlas marks what the atlas held dirty,
// so the next flush uploads it. The old texture stays (text drawn earlier this frame uses it):
// the atlas doubles each time, so all of them together stay under the newest one's size.
@(private = "file")
gl_atlas_resized :: proc(data: rawptr, w, h: int) {
	vg := (^nvg.Context)(data)
	vg.fontImages[0] = vg.params.renderCreateTexture(vg.params.userPtr, .Alpha, w, h, {}, nil)
}

@(private = "file")
on_gl_unrealize :: proc "c" (area: ^GtkWidget, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	gtk_gl_area_make_current(area)
	gl_release((^Gl_Canvas)(h.extra))
}

// c stops drawing with its nanovg context. Its textures and buffers go now, in the current GL
// context, and the last canvas takes the nanovg context along; with `later` they go at that
// context's next frame, and the nanovg context stays (gl_vg_destroy).
gl_release :: proc(c: ^Gl_Canvas, later := false) {
	if c.scratch[1] != 0 do gl.DeleteFramebuffers(1, &c.scratch[1])
	if c.scratch[0] != 0 do gl.DeleteTextures(1, &c.scratch[0])
	c.scratch, c.target = {}, 0
	if g := c.g; g != nil {
		for key, im in g.images do if key.owner == c {
			if later do append(&g.dead_images, im.id)
			else do nvg.DeleteImage(g.vg, im.id)
			delete_key(&g.images, key)
		}
		if later do append(&g.dead_vbos, ..c.vbos[:])
		else if len(c.vbos) > 0 do gl.DeleteBuffers(i32(len(c.vbos)), raw_data(c.vbos))
		c.g, c.vg = nil, nil
		g.users -= 1
		if g.users == 0 && !later do gl_vg_destroy(g)
	}
	delete(c.vbos)
	c.vbos, c.used = {}, 0
}

// Disposed canvases' textures and buffers, in g's GL context (current).
gl_flush_dead :: proc(g: ^Gl_Vg) {
	for id in g.dead_images do nvg.DeleteImage(g.vg, id)
	if len(g.dead_vbos) > 0 do gl.DeleteBuffers(i32(len(g.dead_vbos)), raw_data(g.dead_vbos))
	clear(&g.dead_images)
	clear(&g.dead_vbos)
}

// g's GL context current.
gl_vg_destroy :: proc(g: ^Gl_Vg) {
	if g.vg != nil {
		gl_flush_dead(g)
		for _, im in g.images do nvg.DeleteImage(g.vg, im.id)
		nvgl.Destroy(g.vg)
	}
	if g.trace.prog != 0 {
		gl.DeleteProgram(g.trace.prog)
		gl.DeleteVertexArrays(1, &g.trace.vao)
	}
	delete(g.fonts)
	for b in g.font_bytes do gl_font_bytes_put(b)
	delete(g.font_bytes)
	for k in g.sys_fonts do delete(k)
	delete(g.sys_fonts)
	delete(g.images)
	delete(g.em)
	delete(g.dead_images)
	delete(g.dead_vbos)
	g^ = {}
}

@(private = "file")
on_gl_render :: proc "c" (area: ^GtkWidget, _: rawptr, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	context = h.ctx
	c := (^Gl_Canvas)(h.extra)
	vp: [4]i32
	gl.GetIntegerv(gl.VIEWPORT, &vp[0])
	when NV_GTK != 3 do gl_retarget(c, vp)
	gl_frame(h, c, gx_widget_width(area), gx_widget_height(area), vp[2], vp[3], {})
	return true
}

// GTK 4's area draws into one of a few textures: gtkglarea.c's ensure_texture takes the newest one
// GSK has let go of. While the area shows, GSK holds the one it displays, so renders alternate;
// after an unmap (the drawer closed, a page pushed over it) the first render gets the texture its
// previous render drew. Seen with Mesa 26.0.8's iris on Intel Arc (Meteor Lake) and GTK 4.22.4:
// every draw of that render is lost while its clear lands, so the canvas comes up empty until its
// next render (the cause inside the driver is unknown; llvmpipe draws it). A draw into another
// framebuffer first makes the render's draws land. A GTK that picks textures otherwise would skip
// this check, harmlessly; once neither still loses the draws, it can go.
@(private = "file")
gl_retarget :: proc(c: ^Gl_Canvas, vp: [4]i32) {
	tex: i32
	gl.GetFramebufferAttachmentParameteriv(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &tex)
	again := tex == c.target
	c.target = tex
	if !again || c.vg == nil do return
	fb: i32
	gl.GetIntegerv(gl.FRAMEBUFFER_BINDING, &fb)
	if c.scratch[1] == 0 {
		gl.GenTextures(1, &c.scratch[0])
		gl.BindTexture(gl.TEXTURE_2D, c.scratch[0])
		gl.TexImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, nil)
		gl.BindTexture(gl.TEXTURE_2D, 0)
		gl.GenFramebuffers(1, &c.scratch[1])
		gl.BindFramebuffer(gl.FRAMEBUFFER, c.scratch[1])
		gl.FramebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, c.scratch[0], 0)
	} else {
		gl.BindFramebuffer(gl.FRAMEBUFFER, c.scratch[1])
	}
	gl.Viewport(0, 0, 1, 1)
	nvg.BeginFrame(c.vg, 1, 1, 1)
	gl_fill_rect(c.vg, 0, 0, 1, 1, {0, 0, 0, 1})
	nvg.EndFrame(c.vg)
	gl.BindFramebuffer(gl.FRAMEBUFFER, u32(fb))
	gl.Viewport(vp[0], vp[1], vp[2], vp[3])
}

// One frame of the canvas into the current framebuffer (fb_w × fb_h pixels for w × ht points),
// cleared to `clear` first.
gl_frame :: proc(h: ^Canvas_State, c: ^Gl_Canvas, w, ht, fb_w, fb_h: i32, clear: Color) {
	gl.ClearColor(clear.r, clear.g, clear.b, clear.a)
	gl.Clear(gl.COLOR_BUFFER_BIT | gl.STENCIL_BUFFER_BIT)
	if c.vg == nil || w <= 0 || ht <= 0 do return
	g := c.g
	if len(g.dead_images) > 0 || len(g.dead_vbos) > 0 do gl_flush_dead(g)
	ratio := f32(fb_w) / f32(w)
	nvg.BeginFrame(c.vg, f32(w), f32(ht), ratio)
	c.view, c.ratio, c.fb_h = {f32(w), f32(ht)}, ratio, fb_h
	c.used = 0
	c.drawing = true
	c.gen += 1
	canvas_draw_notify(h, c, f64(w), f64(ht))
	c.drawing = false
	nvg.EndFrame(c.vg)
	// Its images not drawn this time go.
	for key, im in g.images do if key.owner == c && im.gen != c.gen {
		nvg.DeleteImage(c.vg, im.id)
		delete_key(&g.images, key)
	}
}

// ---- the Painter on nanovg (canvas_linux.odin's _ops come here for a gpu canvas) ----

// nil for cairo, including a Painter without a canvas (an image's, image_linux.odin).
gl_of :: #force_inline proc "contextless" (p: ^Painter) -> ^nvg.Context {
	return p.h != nil && p.h.canvas.gpu ? (^Gl_Canvas)(p.native).vg : nil
}

// An opaque fill of the whole canvas before anything else is drawn is a glClear: a full-screen pass
// of nanovg's shader less, which tile-based GPUs (the AM62's PowerVR) feel.
gl_clear_fill :: proc(p: ^Painter, x, y, w, h: f64, color: Color) -> bool {
	c := (^Gl_Canvas)(p.native)
	vg := c.vg
	if color.a < 1 || len((^nvgl.Context)(vg.params.userPtr).calls) > 0 do return false
	st := &vg.states[vg.nstates - 1]
	if st.xform != {1, 0, 0, 1, 0, 0} || st.scissor.extent[0] >= 0 do return false
	if x > 0 || y > 0 || x + w < f64(c.view.x) || y + h < f64(c.view.y) do return false
	gl.ClearColor(color.r, color.g, color.b, 1)
	gl.Clear(gl.COLOR_BUFFER_BIT)
	return true
}

gl_fill_rect :: proc(vg: ^nvg.Context, x, y, w, h: f64, color: Color) {
	nvg.BeginPath(vg)
	nvg.Rect(vg, f32(x), f32(y), f32(w), f32(h))
	nvg.FillColor(vg, color)
	nvg.Fill(vg)
}

nvg_fill :: proc(vg: ^nvg.Context, color: Color) {
	nvg.FillColor(vg, color)
	nvg.Fill(vg)
}

gl_stroke :: proc(vg: ^nvg.Context, color: Color, width: f64, cap: nvg.LineCapType = .BUTT, join: nvg.LineCapType = .MITER) {
	nvg.StrokeColor(vg, color)
	nvg.StrokeWidth(vg, f32(width))
	nvg.LineCap(vg, cap)
	nvg.LineJoin(vg, join)
	nvg.Stroke(vg)
}

gl_stroke_rect :: proc(vg: ^nvg.Context, x, y, w, h: f64, color: Color, width: f64) {
	nvg.BeginPath(vg)
	nvg.Rect(vg, f32(x), f32(y), f32(w), f32(h))
	gl_stroke(vg, color, width)
}

// nanovg merges a path's points closer than its distTol (0.01 / the pixel ratio); a path left with
// one point indexes pts[-1] in __flattenPaths. Paths within this of their first point are drawn
// as cairo draws them instead: nothing, or a round cap's dot.
GL_MERGE_TOL :: 0.01

gl_degenerate :: proc "contextless" (points: [][2]f64) -> bool {
	for pt in points[1:] do if abs(pt.x - points[0].x) > GL_MERGE_TOL || abs(pt.y - points[0].y) > GL_MERGE_TOL do return false
	return true
}

gl_draw_line :: proc(vg: ^nvg.Context, x0, y0, x1, y1: f64, color: Color, width: f64) {
	nvg.BeginPath(vg)
	if gl_degenerate({{x0, y0}, {x1, y1}}) { // the round caps' dot
		nvg.Circle(vg, f32(x0), f32(y0), f32(width / 2))
		nvg_fill(vg, color)
		return
	}
	nvg.MoveTo(vg, f32(x0), f32(y0))
	nvg.LineTo(vg, f32(x1), f32(y1))
	gl_stroke(vg, color, width, .ROUND)
}

// The segments as one path (one stroke call); a degenerate one is gl_draw_line's dot.
gl_draw_lines :: proc(vg: ^nvg.Context, segments: [][4]f64, color: Color, width: f64) {
	n := 0
	nvg.BeginPath(vg)
	for s in segments {
		if gl_degenerate({{s[0], s[1]}, {s[2], s[3]}}) do continue
		nvg.MoveTo(vg, f32(s[0]), f32(s[1]))
		nvg.LineTo(vg, f32(s[2]), f32(s[3]))
		n += 1
	}
	if n > 0 do gl_stroke(vg, color, width, .ROUND)
	if n < len(segments) {
		for s in segments do if gl_degenerate({{s[0], s[1]}, {s[2], s[3]}}) do gl_draw_line(vg, s[0], s[1], s[2], s[3], color, width)
	}
}

// false: too small to draw (gl_degenerate), with no path made.
gl_ellipse :: proc(vg: ^nvg.Context, x, y, w, h: f64) -> bool {
	if abs(w) <= 2 * GL_MERGE_TOL && abs(h) <= 2 * GL_MERGE_TOL do return false
	nvg.BeginPath(vg)
	nvg.Ellipse(vg, f32(x + w / 2), f32(y + h / 2), f32(w / 2), f32(h / 2))
	return true
}

gl_stroke_arc :: proc(vg: ^nvg.Context, cx, cy, radius, start, sweep: f64, color: Color, width: f64) {
	a0 := start * math.PI / 180
	a1 := a0 + sweep * math.PI / 180
	if abs(radius * (a1 - a0)) <= GL_MERGE_TOL do return
	nvg.BeginPath(vg)
	nvg.Arc(vg, f32(cx), f32(cy), f32(radius), f32(a0), f32(a1), sweep >= 0 ? .CW : .CCW)
	gl_stroke(vg, color, width)
}

gl_stroke_polyline :: proc(vg: ^nvg.Context, points: [][2]f64, color: Color, width: f64) {
	if gl_degenerate(points) do return // butt caps: nothing
	nvg.BeginPath(vg)
	nvg.MoveTo(vg, f32(points[0].x), f32(points[0].y))
	for pt in points[1:] do nvg.LineTo(vg, f32(pt.x), f32(pt.y))
	gl_stroke(vg, color, width, .BUTT, .ROUND)
}

// stroke_trace: each segment a quad over what nanovg queued (flushed first, so the order holds), in
// its current transform and clip, its edges faded over a pixel by the distance from the line. As
// nanovg's strokes but with a shader that does only that: a dense trace in nanovg's general one
// cost the AM62's PowerVR more than the rest of the frame. Plain GL lines shimmered as the trace
// moved and dropped segments shorter than a pixel.
gl_stroke_trace :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	c := (^Gl_Canvas)(p.native)
	vg := c.vg
	if len(points) < 2 do return
	if !gl_trace_ready(c) {
		gl_stroke_polyline(vg, points, color, width)
		return
	}
	st := &vg.states[vg.nstates - 1]
	xf := st.xform
	r := c.ratio
	half := f32(width) / 2 // in points; reach adds the fringe
	reach := half + 1 / r
	verts := make([dynamic]f32, 0, 18 * (len(points) - 1), context.temp_allocator)
	px := xf[0] * f32(points[0].x) + xf[2] * f32(points[0].y) + xf[4]
	py := xf[1] * f32(points[0].x) + xf[3] * f32(points[0].y) + xf[5]
	for pt in points[1:] {
		x := xf[0] * f32(pt.x) + xf[2] * f32(pt.y) + xf[4]
		y := xf[1] * f32(pt.x) + xf[3] * f32(pt.y) + xf[5]
		dx, dy := x - px, y - py
		l := math.sqrt(dx * dx + dy * dy)
		if l < 1e-4 do continue // the next segment starts from the same point
		dx, dy = dx / l, dy / l
		nx, ny := -dy * reach, dx * reach
		ex, ey := dx * half, dy * half // square ends: zigzag joins stay closed
		ax, ay, bx, by := px - ex, py - ey, x + ex, y + ey
		d := reach * r
		append(&verts,
			ax + nx, ay + ny, d, ax - nx, ay - ny, -d, bx + nx, by + ny, d,
			bx + nx, by + ny, d, ax - nx, ay - ny, -d, bx - nx, by - ny, -d)
		px, py = x, y
	}
	if len(verts) == 0 do return
	if vg.textureDirty {
		nvg.__flushTextTexture(vg)
		vg.textureDirty = false
	}
	vg.params.renderFlush(vg.params.userPtr)

	t := &c.g.trace
	gl.UseProgram(t.prog)
	gl.Uniform2f(t.u_view, c.view.x, c.view.y)
	gl.Uniform4f(t.u_color, color.r, color.g, color.b, color.a)
	gl.Uniform1f(t.u_half, half * r)
	gl.Enable(gl.BLEND)
	gl.BlendFuncSeparate(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA, gl.ONE, gl.ONE_MINUS_SRC_ALPHA)
	if ex := st.scissor.extent; ex[0] >= 0 { // its bounding box in framebuffer pixels
		m := st.scissor.xform
		hw, hh := abs(m[0]) * ex[0] + abs(m[2]) * ex[1], abs(m[1]) * ex[0] + abs(m[3]) * ex[1]
		gl.Enable(gl.SCISSOR_TEST)
		gl.Scissor(i32((m[4] - hw) * r), c.fb_h - i32((m[5] + hh) * r), i32(2 * hw * r + 0.5), i32(2 * hh * r + 0.5))
	}
	if c.used == len(c.vbos) {
		vbo: u32
		gl.GenBuffers(1, &vbo)
		append(&c.vbos, vbo)
	}
	gl.BindVertexArray(t.vao)
	gl.BindBuffer(gl.ARRAY_BUFFER, c.vbos[c.used])
	c.used += 1
	gl.BufferData(gl.ARRAY_BUFFER, len(verts) * size_of(f32), raw_data(verts), gl.STREAM_DRAW)
	gl.EnableVertexAttribArray(0)
	gl.EnableVertexAttribArray(1)
	gl.VertexAttribPointer(0, 2, gl.FLOAT, gl.FALSE, 3 * size_of(f32), 0)
	gl.VertexAttribPointer(1, 1, gl.FLOAT, gl.FALSE, 3 * size_of(f32), 2 * size_of(f32))
	gl.DrawArrays(gl.TRIANGLES, 0, i32(len(verts) / 3))
	gl.Disable(gl.SCISSOR_TEST)
	gl.BindVertexArray(0)
	gl.BindBuffer(gl.ARRAY_BUFFER, 0)
	gl.UseProgram(0)
}

// The trace program, made once per GL context; false: it didn't build (nanovg strokes instead).
@(private = "file")
gl_trace_ready :: proc(c: ^Gl_Canvas) -> bool {
	t := &c.g.trace
	if t.tried do return t.prog != 0
	t.tried = true
	head := c.g.gles ? "#version 300 es\nprecision highp float;\n" : "#version 150\n"
	vs := strings.concatenate({head, `uniform vec2 view;
in vec2 pos;
in float dist;
out float d;
void main() {
	d = dist;
	gl_Position = vec4(2.0 * pos.x / view.x - 1.0, 1.0 - 2.0 * pos.y / view.y, 0.0, 1.0);
}
`}, context.temp_allocator)
	fs := strings.concatenate({head, `uniform vec4 color;
uniform float half_width;
in float d;
out vec4 outColor;
void main() { outColor = vec4(color.rgb, color.a * clamp(half_width + 0.5 - abs(d), 0.0, 1.0)); }
`}, context.temp_allocator)
	prog := gl.CreateProgram()
	for src, i in ([2]string{vs, fs}) {
		sh := gl.CreateShader(i == 0 ? gl.VERTEX_SHADER : gl.FRAGMENT_SHADER)
		cs := cstring(raw_data(src))
		n := i32(len(src))
		gl.ShaderSource(sh, 1, &cs, &n)
		gl.CompileShader(sh)
		ok: i32
		gl.GetShaderiv(sh, gl.COMPILE_STATUS, &ok)
		gl.AttachShader(prog, sh)
		gl.DeleteShader(sh)
		if ok == 0 {
			gl.DeleteProgram(prog)
			return false
		}
	}
	gl.BindAttribLocation(prog, 0, "pos")
	gl.BindAttribLocation(prog, 1, "dist")
	gl.LinkProgram(prog)
	ok: i32
	gl.GetProgramiv(prog, gl.LINK_STATUS, &ok)
	if ok == 0 {
		gl.DeleteProgram(prog)
		return false
	}
	t.prog = prog
	t.u_view = gl.GetUniformLocation(prog, "view")
	t.u_color = gl.GetUniformLocation(prog, "color")
	t.u_half = gl.GetUniformLocation(prog, "half_width")
	gl.GenVertexArrays(1, &t.vao)
	return true
}

// nanovg makes a single path's winding solid whichever way the points go.
gl_fill_polygon :: proc(vg: ^nvg.Context, points: [][2]f64, color: Color) {
	if gl_degenerate(points) do return
	nvg.BeginPath(vg)
	nvg.MoveTo(vg, f32(points[0].x), f32(points[0].y))
	for pt in points[1:] do nvg.LineTo(vg, f32(pt.x), f32(pt.y))
	nvg.ClosePath(vg)
	nvg_fill(vg, color)
}

gl_clip_push :: proc(vg: ^nvg.Context, x, y, w, h: f64) {
	nvg.Save(vg)
	nvg.IntersectScissor(vg, f32(x), f32(y), f32(w), f32(h))
}

gl_clip_pop :: proc(vg: ^nvg.Context) {
	nvg.Restore(vg)
}

gl_alpha_push :: proc(vg: ^nvg.Context, alpha: f32) {
	nvg.Save(vg)
	nvg.GlobalAlpha(vg, nvg.__getState(vg).alpha * alpha)
}

gl_transform_push :: proc(vg: ^nvg.Context, cx, cy, angle, sx, sy: f64) {
	nvg.Save(vg)
	nvg.Translate(vg, f32(cx), f32(cy))
	if sx != 1 || sy != 1 do nvg.Scale(vg, f32(sx), f32(sy))
	nvg.Rotate(vg, f32(angle))
	nvg.Translate(vg, f32(-cx), f32(-cy))
}

// Selects the style's face and size; false when there is none (the text is then not drawn).
@(private = "file")
gl_font :: proc(c: ^Gl_Canvas, style: Text_Style) -> bool {
	vg := c.vg
	bold, italic := style.weight >= .Semibold, style.italic
	id := -1
	if f := style.font; f != nil {
		italic ||= f.italic
		if style.weight == .Default do bold = f.weight >= 600
		// cairo selects the family's bold / italic face by name: so does this, among the loaded fonts.
		face := f
		if (f.weight >= 600) != bold || f.italic != italic {
			for o in g_gl_font_list do if o.family == f.family && (o.weight >= 600) == bold && o.italic == italic {
				face = o
				break
			}
		}
		id = gl_font_id(c, face)
	} else {
		id = gl_sys_font(c, bold, italic)
	}
	if id < 0 do return false
	nvg.FontFaceId(vg, id)
	// cairo's size is the em; fontstash's is ascent - descent (stbtt_ScaleForPixelHeight).
	nvg.FontSize(vg, f32(style.size) * c.g.em[id])
	nvg.TextLetterSpacing(vg, f32(style.letter_spacing)) // after every glyph, as the advance counts it
	nvg.TextAlign(vg, .LEFT, .BASELINE)
	return true
}

@(private = "file")
gl_font_id :: proc(c: ^Gl_Canvas, f: ^Font) -> int {
	if id, ok := c.g.fonts[f.id]; ok do return id
	bytes := (^[]u8)(f.extra)
	id := -1
	if bytes != nil {
		name := strings.concatenate({f.family, f.italic ? ":i" : "", f.weight >= 600 ? ":b" : ""}, context.temp_allocator)
		id = nvg.CreateFontMem(c.vg, name, bytes^, false)
		if id >= 0 {
			c.g.em[id] = font_em_factor(bytes^)
			g_gl_font_bytes[bytes] += 1
			append(&c.g.font_bytes, bytes)
		}
	}
	c.g.fonts[f.id] = id
	return id
}

// fontconfig's files, read once for every nanovg context (fontstash keeps the bytes, no copy).
@(private = "file") g_gl_font_files: map[string][]u8

// A Font's bytes, per nanovg context reading them: a freed Font's stay until the last one goes,
// since fontstash has no way to drop a font.
g_gl_font_bytes: map[^[]u8]int
g_gl_font_freed: map[^[]u8]struct{}

gl_font_bytes_put :: proc(b: ^[]u8) {
	n := g_gl_font_bytes[b] - 1
	if n > 0 {
		g_gl_font_bytes[b] = n
		return
	}
	delete_key(&g_gl_font_bytes, b)
	if _, freed := g_gl_font_freed[b]; freed {
		delete_key(&g_gl_font_freed, b)
		delete(b^)
		free(b)
	}
}

// fontconfig's sans-serif face for the weight and slant, by file.
@(private = "file")
gl_sys_font :: proc(c: ^Gl_Canvas, bold, italic: bool) -> int {
	key := strings.concatenate({"sans-serif", bold ? ":bold" : "", italic ? ":italic" : ""}, context.temp_allocator)
	if id, ok := c.g.sys_fonts[key]; ok do return id
	id := -1
	pat := FcNameParse(strings.clone_to_cstring(key, context.temp_allocator))
	if pat != nil {
		FcConfigSubstitute(nil, pat, 0) // FcMatchPattern
		FcDefaultSubstitute(pat)
		res: i32
		if m := FcFontMatch(nil, pat, &res); m != nil {
			file: cstring
			if FcPatternGetString(m, "file", 0, &file) == 0 {
				data, have := g_gl_font_files[string(file)]
				if !have {
					if bytes, err := os.read_entire_file(string(file), context.allocator); err == nil {
						data = bytes
						g_gl_font_files[strings.clone(string(file))] = data
					}
				}
				if data != nil {
					id = nvg.CreateFontMem(c.vg, key, data, false)
					if id >= 0 do c.g.em[id] = font_em_factor(data)
				}
			}
			FcPatternDestroy(m)
		}
		FcPatternDestroy(pat)
	}
	c.g.sys_fonts[strings.clone(key)] = id
	return id
}

gl_draw_text :: proc(p: ^Painter, text: string, x, y: f64, style: Text_Style) {
	c := (^Gl_Canvas)(p.native)
	if !gl_font(c, style) do return
	asc, desc, _ := nvg.TextMetrics(c.vg)
	baseline, _ := text_line_box(f64(asc), f64(-desc), style)
	nvg.FillColor(c.vg, style.color)
	nvg.Text(c.vg, f32(x), f32(y + baseline), text)
}

gl_draw_text_rotated :: proc(p: ^Painter, text: string, x, y, angle: f64, style: Text_Style) {
	c := (^Gl_Canvas)(p.native)
	nvg.Save(c.vg)
	nvg.Translate(c.vg, f32(x), f32(y))
	nvg.Rotate(c.vg, f32(angle))
	gl_draw_text(p, text, 0, 0, style)
	nvg.Restore(c.vg)
}

gl_measure_text :: proc(p: ^Painter, text: string, style: Text_Style) -> (width, height: f64) {
	c := (^Gl_Canvas)(p.native)
	if !gl_font(c, style) do return 0, 0
	asc, desc, _ := nvg.TextMetrics(c.vg)
	_, height = text_line_box(f64(asc), f64(-desc), style)
	w := f64(nvg.TextBounds(c.vg, 0, 0, text))
	if text != "" do w += style.letter_spacing // fontstash spaces between glyphs only
	return w, height
}

// A bitmap is uploaded when its pixels changed since the last upload (Bitmap.version: a video
// frame changes in place, a new bitmap may reuse a freed surface's address), as RGBA from the
// cairo surface's premultiplied BGRA; otherwise the texture is drawn as it is. Nearest sampling is
// an image of its own (nanovg's flags are the image's), kept under the surface's address + 1.
gl_draw_image :: proc(p: ^Painter, b: ^Bitmap, x, y, w, h: f64, smooth: bool, alpha: f32) {
	c := (^Gl_Canvas)(p.native)
	surf := (^cairo_surface_t)(b.native)
	if surf == nil do return
	key := Gl_Image_Key{c, smooth ? rawptr(surf) : rawptr(uintptr(surf) + 1)}
	im, ok := c.g.images[key]
	if !ok || im.version != b.version || im.w != b.width || im.h != b.height {
		cairo_surface_flush(surf)
		stride := int(cairo_image_surface_get_stride(surf))
		src := cairo_image_surface_get_data(surf)
		if src == nil do return
		px := make([]u8, b.width * b.height * 4, context.temp_allocator)
		for row in 0 ..< b.height {
			for col in 0 ..< b.width {
				s := src[row * stride + col * 4:]
				d := px[(row * b.width + col) * 4:]
				d[0], d[1], d[2], d[3] = s[2], s[1], s[0], s[3]
			}
		}
		if ok && im.w == b.width && im.h == b.height {
			nvg.UpdateImage(c.vg, im.id, px)
		} else {
			if ok do nvg.DeleteImage(c.vg, im.id)
			flags: nvg.ImageFlags = {.PREMULTIPLIED}
			if !smooth do flags += {.NEAREST}
			im.id = nvg.CreateImageRGBA(c.vg, b.width, b.height, flags, px)
			im.w, im.h = b.width, b.height
		}
		im.version = b.version
	}
	im.gen = c.gen
	c.g.images[key] = im
	id := im.id
	paint := nvg.ImagePattern(f32(x), f32(y), f32(w), f32(h), 0, id, alpha)
	nvg.BeginPath(c.vg)
	nvg.Rect(c.vg, f32(x), f32(y), f32(w), f32(h))
	nvg.FillPaint(c.vg, paint)
	nvg.Fill(c.vg)
}

// (hhea ascender - descender) / head unitsPerEm of a TrueType / OpenType font (the first face of
// a collection); 1.2 when the tables can't be read.
@(private = "file")
font_em_factor :: proc(data: []u8) -> f32 {
	u16be :: proc(b: []u8, at: int) -> (int, bool) {
		v, ok := endian.get_u16(b[at:] if at < len(b) else nil, .Big)
		return int(v), ok
	}
	u32be :: proc(b: []u8, at: int) -> (int, bool) {
		v, ok := endian.get_u32(b[at:] if at < len(b) else nil, .Big)
		return int(v), ok
	}
	base := 0
	if len(data) >= 16 && string(data[:4]) == "ttcf" {
		first, ok := u32be(data, 12)
		if !ok do return 1.2
		base = first
	}
	n, ok := u16be(data, base + 4)
	if !ok do return 1.2
	upem, asc, desc := 0, 0, 0
	for i in 0 ..< n {
		rec := base + 12 + i * 16
		if rec + 16 > len(data) do break
		tag := string(data[rec:][:4])
		off, _ := u32be(data, rec + 8)
		switch tag {
		case "head":
			upem, _ = u16be(data, off + 18)
		case "hhea":
			a, _ := u16be(data, off + 4)
			d, _ := u16be(data, off + 6)
			asc, desc = int(i16(a)), int(i16(d))
		}
	}
	if upem <= 0 || asc - desc <= 0 do return 1.2
	return f32(asc - desc) / f32(upem)
}
