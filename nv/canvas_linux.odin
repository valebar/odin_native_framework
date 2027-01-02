#+build linux:default
#+private
package nv

// Linux canvas backend: a GtkDrawingArea drawn with cairo, a GtkGestureDrag for the pointer
// (it reports offsets from the start point, so Move / Up add them back), GtkGestureZoom and
// GtkGestureRotate for a pinch, and the wheel / touchpad. How the area draws and how the gestures
// and the wheel are attached differ between GTK 4 and 3: canvas_gtk4_linux.odin /
// canvas_gtk3_linux.odin.

import "core:math"
import "core:strings"

@(private)
_canvas_init :: proc(h: ^Canvas_State) {
	// GTK 3's Wayland GL canvas can't show what lies under it: an overlay (no input) draws with cairo.
	if h.canvas.gpu && canvas_passive(h.canvas) && wl_gl_active() do h.canvas.gpu = false
	if h.canvas.see_through do h.canvas.gpu = false // the GL area has no alpha: opaque
	if h.canvas.gpu {
		gl_canvas_init(h)
		return
	}
	h.extra = scope_new_in(Linux_Canvas)
	area := canvas_area_new(h) // drawn by on_canvas_draw
	canvas_adopt(h, area, canvas_dispose)
}

// Makes `area` h's widget: its size, its input, and `dispose` when the scope dies.
canvas_adopt :: proc(h: ^Canvas_State, area: ^GtkWidget, dispose: proc(data: rawptr)) {
	gtk_widget_set_hexpand(area, true)
	gtk_widget_set_vexpand(area, true)
	// A passive canvas is no pointer target: what is under it gets the press.
	if canvas_passive(h.canvas) do gx_widget_set_can_target(area, false)
	else do canvas_add_controllers(h, area)
	// The canvas holds its own reference, so a pending tick can still be removed when the scope dies.
	g_object_ref_sink(area)
	scope_on_dispose(dispose, h)
	h.root = View(area)
	h.view = area
}

// Per-canvas redraw state (Canvas_State.extra, in the page's arena).
@(private) Linux_Canvas :: struct {
	drawing: bool,  // inside the draw func
	tick:    guint, // the pending tick callback (canvas_tick), 0 when none
	hover:   [2]f64, // the pointer over the canvas (motion), while `hovering`
	hovering: bool,
	gestures: [3]^GtkEventController, // GTK 3's drag, zoom and rotate: the widget doesn't own them
	focus_wanted: bool, // canvas_focus before the area was mapped: on its map
	direct:  bool,  // draws itself on the frame clock, outside GTK's paint (a Wayland subsurface's)
}

@(private)
canvas_dispose :: proc(data: rawptr) {
	h := (^Canvas_State)(data)
	c := (^Linux_Canvas)(h.extra)
	if c.tick != 0 do gtk_widget_remove_tick_callback((^GtkWidget)(h.view), c.tick)
	canvas_release_gestures(c)
	g_object_unref(h.view)
}

@(private)
canvas_release_gestures :: proc(c: ^Linux_Canvas) {
	for &g in c.gestures do if g != nil {
		g_object_unref(g)
		g = nil
	}
}

// A queue_draw issued from inside the canvas's own draw func is lost (GTK clears the flag when the
// snapshot returns), so a redraw it asks for waits for the next frame clock tick, one at most per
// canvas: that is how a canvas animates (the Bench, Progress).
@(private)
_canvas_redraw :: proc(h: ^Canvas_State) {
	c := (^Linux_Canvas)(h.extra)
	if c.direct do wl_gl_redraw(h)
	else if c.drawing do canvas_request_tick(h)
	else do gtk_widget_queue_draw((^GtkWidget)(h.view))
}

// A redraw at the next frame clock tick.
canvas_request_tick :: proc(h: ^Canvas_State) {
	c := (^Linux_Canvas)(h.extra)
	if c.tick == 0 do c.tick = gtk_widget_add_tick_callback((^GtkWidget)(h.view), rawptr(canvas_tick), h, nil)
}

@(private)
canvas_tick :: proc "c" (area: ^GtkWidget, clock: rawptr, user: gpointer) -> gboolean {
	h := (^Canvas_State)(user)
	if !canvas_frame_due(h, f64(gdk_frame_clock_get_frame_time(clock)) / 1e6) do return G_SOURCE_CONTINUE
	c := (^Linux_Canvas)(h.extra)
	c.tick = 0
	if c.direct {
		context = h.ctx
		wl_gl_render(h)
	} else {
		gtk_widget_queue_draw(area)
	}
	return G_SOURCE_REMOVE
}

@(private)
cairo_of :: #force_inline proc "contextless" (p: ^Painter, c: Color) -> ^cairo_t {
	cr := (^cairo_t)(p.native)
	cairo_set_source_rgba(cr, f64(c.r), f64(c.g), f64(c.b), f64(c.a))
	cairo_new_path(cr)
	return cr
}

@(private)
_fill_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	if vg := gl_of(p); vg != nil {
		if !gl_clear_fill(p, x, y, w, h, color) do gl_fill_rect(vg, x, y, w, h, color)
		return
	}
	cr := cairo_of(p, color)
	cairo_rectangle(cr, x, y, w, h)
	cairo_fill(cr)
}

@(private)
_stroke_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	if vg := gl_of(p); vg != nil { gl_stroke_rect(vg, x, y, w, h, color, width); return }
	cr := cairo_of(p, color)
	cairo_set_line_width(cr, width)
	cairo_rectangle(cr, x, y, w, h)
	cairo_stroke(cr)
}

// A cairo trace's segments per stroke (nv.js' POLYLINE_RUN).
TRACE_RUN :: 32

// stroke_trace: quads on the GPU canvas; on cairo, runs of TRACE_RUN segments, each from the last
// one's end. One stroke over a dense, self-crossing trace costs cairo seconds on the AM62 (a 15k
// point recorder trace into a thumbnail: 1.6–13.7 s; in runs 0.14–0.36 s). Joints between runs
// have butt ends, as on the web.
@(private)
_stroke_trace_linux :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	if gl_of(p) != nil {
		gl_stroke_trace(p, points, color, width)
		return
	}
	cr := cairo_of(p, color)
	cairo_set_line_width(cr, width)
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND)
	for s := 0; s + 1 < len(points); s += TRACE_RUN {
		e := min(len(points) - 1, s + TRACE_RUN)
		cairo_move_to(cr, points[s].x, points[s].y)
		for pt in points[s + 1:e + 1] do cairo_line_to(cr, pt.x, pt.y)
		cairo_stroke(cr)
	}
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_MITER)
}

// draw_lines on the GPU canvas; false on a cairo one.
@(private)
_draw_lines_gpu :: proc(p: ^Painter, segments: [][4]f64, color: Color, width: f64) -> bool {
	vg := gl_of(p)
	if vg == nil do return false
	gl_draw_lines(vg, segments, color, width)
	return true
}

@(private)
_draw_line :: proc(p: ^Painter, x0, y0, x1, y1: f64, color: Color, width: f64) {
	if vg := gl_of(p); vg != nil { gl_draw_line(vg, x0, y0, x1, y1, color, width); return }
	cr := cairo_of(p, color)
	cairo_set_line_width(cr, width)
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
	cairo_move_to(cr, x0, y0)
	cairo_line_to(cr, x1, y1)
	cairo_stroke(cr)
}

// A unit circle scaled to the rect. The path is kept after restore, so a stroke isn't scaled.
@(private)
ellipse_path :: proc "contextless" (cr: ^cairo_t, x, y, w, h: f64) {
	cairo_save(cr)
	cairo_translate(cr, x + w / 2, y + h / 2)
	cairo_scale(cr, w / 2, h / 2)
	cairo_arc(cr, 0, 0, 1, 0, 2 * math.PI)
	cairo_restore(cr)
}

@(private)
_fill_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	if vg := gl_of(p); vg != nil {
		if gl_ellipse(vg, x, y, w, h) do nvg_fill(vg, color)
		return
	}
	cr := cairo_of(p, color)
	ellipse_path(cr, x, y, w, h)
	cairo_fill(cr)
}

@(private)
_stroke_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	if vg := gl_of(p); vg != nil {
		if gl_ellipse(vg, x, y, w, h) do gl_stroke(vg, color, width)
		return
	}
	cr := cairo_of(p, color)
	cairo_set_line_width(cr, width)
	ellipse_path(cr, x, y, w, h)
	cairo_stroke(cr)
}

// cairo_arc grows clockwise in a y-down space; cairo_of cleared the path, so no line leads in.
// The cap is butt, since _draw_line leaves it round.
@(private)
_stroke_arc :: proc(p: ^Painter, cx, cy, radius, start, sweep: f64, color: Color, width: f64) {
	if vg := gl_of(p); vg != nil { gl_stroke_arc(vg, cx, cy, radius, start, sweep, color, width); return }
	cr := cairo_of(p, color)
	cairo_set_line_width(cr, width)
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)
	a0 := start * math.PI / 180
	cairo_arc(cr, cx, cy, radius, a0, a0 + sweep * math.PI / 180)
	cairo_stroke(cr)
}

// Cairo's toy text API; show_text starts at the baseline, so it moves down by the ascent (scaled
// with a line height's box). A loaded font is selected by family: cairo-ft resolves it through the
// fontconfig config it was added to. The API only knows normal and bold, so Semibold is bold too.
// The toy API has no letter spacing: spaced text is the font's glyphs, each moved by the spacing
// after the ones before it (one glyph a character: the toy API doesn't shape).
@(private)
_draw_text :: proc(p: ^Painter, text: string, x, y: f64, style: Text_Style) {
	if gl_of(p) != nil { gl_draw_text(p, text, x, y, style); return }
	cr := cairo_of(p, style.color)
	ext := canvas_font(cr, style)
	baseline, _ := text_line_box(ext.ascent, ext.descent, style)
	if style.letter_spacing == 0 || text == "" {
		cairo_move_to(cr, x, y + baseline)
		cairo_show_text(cr, strings.clone_to_cstring(text, context.temp_allocator))
		return
	}
	buf: [128]cairo_glyph_t // most texts fit: no allocation
	glyphs := ([^]cairo_glyph_t)(&buf[0])
	n := i32(len(buf))
	if cairo_scaled_font_text_to_glyphs(cairo_get_scaled_font(cr), x, y + baseline, raw_data(text), i32(len(text)), &glyphs, &n, nil, nil, nil) != 0 do return
	for i in 0 ..< n do glyphs[i].x += f64(i) * style.letter_spacing
	cairo_show_glyphs(cr, glyphs, n)
	if glyphs != &buf[0] do cairo_glyph_free(glyphs)
}

// Around a turned matrix (cairo's gstate, nanovg's state), which the clips save and restore too.
@(private)
_draw_text_rotated :: proc(p: ^Painter, text: string, x, y, angle: f64, style: Text_Style) {
	if gl_of(p) != nil { gl_draw_text_rotated(p, text, x, y, angle, style); return }
	cr := (^cairo_t)(p.native)
	cairo_save(cr)
	cairo_translate(cr, x, y)
	cairo_rotate(cr, angle)
	_draw_text(p, text, 0, 0, style)
	cairo_restore(cr)
}

@(private)
_measure_text :: proc(p: ^Painter, text: string, style: Text_Style) -> (width, height: f64) {
	if gl_of(p) != nil do return gl_measure_text(p, text, style)
	return cairo_measure((^cairo_t)(p.native), text, style)
}

// The cairo measure on a scratch 1×1 context kept for the app's life. GTK 3 draws a canvas at the
// window's scale, which the hinted metrics follow (GTK 4's cairo nodes hint at 1).
@(private)
_text_size :: proc(text: string, style: Text_Style) -> (width, height: f64) {
	@(static) cr: ^cairo_t
	@(static) scale: i32
	s := i32(1)
	when NV_GTK == 3 do if g_linux.window != nil do s = max(gtk_widget_get_scale_factor(g_linux.window), 1)
	if cr == nil || s != scale {
		if cr != nil do cairo_destroy(cr)
		surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 1, 1)
		cairo_surface_set_device_scale(surface, f64(s), f64(s))
		cr = cairo_create(surface)
		cairo_surface_destroy(surface) // the context holds it
		scale = s
	}
	return cairo_measure(cr, text, style)
}

@(private)
cairo_measure :: proc(cr: ^cairo_t, text: string, style: Text_Style) -> (width, height: f64) {
	ext := canvas_font(cr, style)
	te: cairo_text_extents_t
	cairo_text_extents(cr, strings.clone_to_cstring(text, context.temp_allocator), &te)
	_, height = text_line_box(ext.ascent, ext.descent, style)
	return te.x_advance + style.letter_spacing * f64(strings.rune_count(text)), height
}

// Selects the style's face and size on `cr`; its extents.
@(private)
canvas_font :: proc(cr: ^cairo_t, style: Text_Style) -> (ext: cairo_font_extents_t) {
	family: cstring = "sans-serif"
	italic, bold := style.italic, style.weight >= .Semibold
	if f := style.font; f != nil {
		family = strings.clone_to_cstring(f.family, context.temp_allocator)
		italic ||= f.italic
		if style.weight == .Default do bold = f.weight >= 600
	}
	cairo_select_font_face(cr, family, italic ? CAIRO_FONT_SLANT_ITALIC : 0, bold ? CAIRO_FONT_WEIGHT_BOLD : 0)
	cairo_set_font_size(cr, style.size)
	cairo_font_extents(cr, &ext)
	return
}

@(private)
on_canvas_drag_begin :: proc "c" (g: ^GtkEventController, x, y: f64, user: gpointer) {
	h := (^Canvas_State)(user)
	context = h.ctx
	if h.canvas.on_key != nil do gtk_widget_grab_focus((^GtkWidget)(h.view))
	canvas_cursor_notify(h, x, y)
	canvas_pointer_notify(h, .Down, x, y, canvas_mods(g))
}

// Focus now when the area shows, else once it is mapped.
@(private)
_canvas_focus :: proc(h: ^Canvas_State) {
	area := (^GtkWidget)(h.view)
	c := (^Linux_Canvas)(h.extra)
	if bool(gtk_widget_get_mapped(area)) {
		gtk_widget_grab_focus(area)
		return
	}
	if !c.focus_wanted do g_signal_connect(area, "map", rawptr(on_canvas_map_focus), h)
	c.focus_wanted = true
}

@(private)
on_canvas_map_focus :: proc "c" (area: ^GtkWidget, user: gpointer) {
	c := (^Linux_Canvas)((^Canvas_State)(user).extra)
	if !c.focus_wanted do return
	c.focus_wanted = false
	gtk_widget_grab_focus(area)
}

// GDK keyvals (gdkkeysyms.h), the keypad's arrows too.
@(private)
canvas_keyval :: proc "contextless" (v: u32) -> (Key, bool) {
	switch v {
	case 0xff51, 0xff96: return .Left, true
	case 0xff53, 0xff98: return .Right, true
	case 0xff52, 0xff97: return .Up, true
	case 0xff54, 0xff99: return .Down, true
	case 0xff1b:         return .Escape, true
	case 0xff0d, 0xff8d: return .Enter, true
	case 0xff09, 0xfe20: return .Tab, true // Shift+Tab is ISO_Left_Tab
	case 0x20:           return .Space, true
	case 0xff55:         return .Page_Up, true
	case 0xff56:         return .Page_Down, true
	case 0xff50:         return .Home, true
	case 0xff57:         return .End, true
	}
	return {}, false
}

@(private)
canvas_drag :: proc "c" (g: ^GtkEventController, dx, dy: f64, h: ^Canvas_State, kind: Pointer) {
	context = h.ctx
	x, y: f64
	gtk_gesture_drag_get_start_point(g, &x, &y)
	canvas_cursor_notify(h, x + dx, y + dy) // a held button's, inside or not
	canvas_pointer_notify(h, kind, x + dx, y + dy, canvas_mods(g))
}

// GtkGestureZoom's scale and GtkGestureRotate's angle delta (radians, clockwise on screen) are since
// their begin; the focal point is the touches' bounding box's centre.
@(private)
canvas_pinch_gtk :: proc "c" (g: ^GtkEventController, h: ^Canvas_State, part: u8, kind: Pointer) {
	context = h.ctx
	x, y: f64
	gtk_gesture_get_bounding_box_center(g, &x, &y)
	canvas_pinch_part(h, part, kind, x, y, canvas_mods(g))
}

@(private)
on_canvas_zoom_begin :: proc "c" (g: ^GtkEventController, _: rawptr, user: gpointer) {
	canvas_pinch_gtk(g, (^Canvas_State)(user), PINCH_ZOOM, .Down)
}

@(private)
on_canvas_zoom_changed :: proc "c" (g: ^GtkEventController, scale: f64, user: gpointer) {
	h := (^Canvas_State)(user)
	h.pinch.scale, h.pinch.vscale = scale, scale
	canvas_pinch_gtk(g, h, PINCH_ZOOM, .Move)
}

@(private)
on_canvas_zoom_end :: proc "c" (g: ^GtkEventController, _: rawptr, user: gpointer) {
	canvas_pinch_gtk(g, (^Canvas_State)(user), PINCH_ZOOM, .Up)
}

@(private)
on_canvas_turn_begin :: proc "c" (g: ^GtkEventController, _: rawptr, user: gpointer) {
	h := (^Canvas_State)(user)
	canvas_pinch_gtk(g, h, PINCH_ROTATE, .Down)
	h.pinch.turn_from = h.pinch.rotation
}

@(private)
on_canvas_turn_changed :: proc "c" (g: ^GtkEventController, _, delta: f64, user: gpointer) {
	h := (^Canvas_State)(user)
	h.pinch.rotation = h.pinch.turn_from + delta * 180 / math.PI
	canvas_pinch_gtk(g, h, PINCH_ROTATE, .Move)
}

@(private)
on_canvas_turn_end :: proc "c" (g: ^GtkEventController, _: rawptr, user: gpointer) {
	canvas_pinch_gtk(g, (^Canvas_State)(user), PINCH_ROTATE, .Up)
}

@(private)
on_canvas_drag_update :: proc "c" (g: ^GtkEventController, dx, dy: f64, user: gpointer) {
	canvas_drag(g, dx, dy, (^Canvas_State)(user), .Move)
}

@(private)
on_canvas_drag_end :: proc "c" (g: ^GtkEventController, dx, dy: f64, user: gpointer) {
	canvas_drag(g, dx, dy, (^Canvas_State)(user), .Up)
}

// One path, butt ends and round joins; the join goes back to miter, which the rects stroke with.
@(private)
_stroke_polyline :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	if vg := gl_of(p); vg != nil { gl_stroke_polyline(vg, points, color, width); return }
	cr := cairo_of(p, color)
	cairo_set_line_width(cr, width)
	cairo_set_line_cap(cr, CAIRO_LINE_CAP_BUTT)
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_ROUND)
	cairo_move_to(cr, points[0].x, points[0].y)
	for pt in points[1:] do cairo_line_to(cr, pt.x, pt.y)
	cairo_stroke(cr)
	cairo_set_line_join(cr, CAIRO_LINE_JOIN_MITER)
}

// cairo's default fill rule is non-zero winding.
@(private)
_fill_polygon :: proc(p: ^Painter, points: [][2]f64, color: Color) {
	if vg := gl_of(p); vg != nil { gl_fill_polygon(vg, points, color); return }
	cr := cairo_of(p, color)
	cairo_move_to(cr, points[0].x, points[0].y)
	for pt in points[1:] do cairo_line_to(cr, pt.x, pt.y)
	cairo_close_path(cr)
	cairo_fill(cr)
}

// The clip is gstate: save / restore bracket it. Nothing is cached across draw calls, so the
// colour, width and font a restore brings back are set again by the next call anyway.
@(private)
_clip_push :: proc(p: ^Painter, x, y, w, h: f64) {
	if vg := gl_of(p); vg != nil { gl_clip_push(vg, x, y, w, h); return }
	cr := (^cairo_t)(p.native)
	cairo_save(cr)
	cairo_new_path(cr)
	cairo_rectangle(cr, x, y, w, h)
	cairo_clip(cr)
}

@(private)
_clip_pop :: proc(p: ^Painter) {
	if vg := gl_of(p); vg != nil { gl_clip_pop(vg); return }
	cairo_restore((^cairo_t)(p.native))
}

// A turned (and scaled) matrix in the gstate (nanovg's state), like the clips.
@(private)
_transform_push :: proc(p: ^Painter, cx, cy, angle: f64, sx: f64 = 1, sy: f64 = 1) {
	if vg := gl_of(p); vg != nil { gl_transform_push(vg, cx, cy, angle, sx, sy); return }
	cr := (^cairo_t)(p.native)
	cairo_save(cr)
	cairo_translate(cr, cx, cy)
	if sx != 1 || sy != 1 do cairo_scale(cr, sx, sy)
	cairo_rotate(cr, angle)
	cairo_translate(cr, -cx, -cy)
}

@(private)
_transform_pop :: proc(p: ^Painter) {
	if vg := gl_of(p); vg != nil { gl_clip_pop(vg); return }
	cairo_restore((^cairo_t)(p.native))
}

// A cairo group painted at the alpha; nanovg's global alpha (per shape) in its state.
@(private)
_alpha_push :: proc(p: ^Painter, alpha: f32) {
	if vg := gl_of(p); vg != nil { gl_alpha_push(vg, alpha); return }
	cairo_push_group((^cairo_t)(p.native))
}

@(private)
_alpha_pop :: proc(p: ^Painter, alpha: f32) {
	if vg := gl_of(p); vg != nil { gl_clip_pop(vg); return }
	cr := (^cairo_t)(p.native)
	cairo_pop_group_to_source(cr)
	cairo_paint_with_alpha(cr, f64(alpha))
}

// A cairo image surface: the cairo drawing of a canvas without its GPU (gl_of answers nil for the
// stand-in canvas), ARGB32 premultiplied in native order (B, G, R, A on little-endian) turned to RGBA.
@(private)
_render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool {
	surface := cairo_image_surface_create(CAIRO_FORMAT_ARGB32, i32(width), i32(height))
	if cairo_image_surface_get_data(surface) == nil { // an error surface (too large, out of memory)
		cairo_surface_destroy(surface)
		return false
	}
	defer cairo_surface_destroy(surface)
	cr := cairo_create(surface)
	c: Linux_Canvas
	h := Canvas_State{extra = &c, ctx = context}
	p := Painter{h = &h, native = cr}
	offscreen_draw(&p, draw, user)
	cairo_destroy(cr)
	cairo_surface_flush(surface)
	data := cairo_image_surface_get_data(surface)
	stride := int(cairo_image_surface_get_stride(surface))
	for y in 0 ..< height {
		row := data[y * stride:]
		dst := out[y * width * 4:]
		for x in 0 ..< width {
			px := (^u32)(&row[x * 4])^
			dst[x * 4], dst[x * 4 + 1], dst[x * 4 + 2], dst[x * 4 + 3] = u8(px >> 16), u8(px >> 8), u8(px), u8(px >> 24)
		}
	}
	offscreen_unpremultiply(out)
	return true
}
