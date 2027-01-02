#+build linux:android
#+private
package nv

import "core:math"
import gl "vendor:OpenGL"
import "vendor:egl"

// Android canvas backend: nv.NvCanvasView (Java shim) forwards onDraw, touches and a mouse's wheel. Drawing goes
// through android.graphics.Canvas, scaled by the display density so units are dp. Two
// anti-aliased Paints (fill, stroke) are kept per canvas; Android_Canvas remembers what they were
// last set to, so a primitive in the same colour (width, font) costs one JNI call, not two or
// more. The memory is cleared per frame. jni_check's ExceptionCheck after every call stays: it
// never enters Java, and it is what turns a bad draw call into a log line instead of an abort.

@(private) ANDROID_ANTI_ALIAS_FLAG :: 1 // Paint.ANTI_ALIAS_FLAG

// Per-canvas draw state (Canvas_State.extra, in the page's arena).
@(private) Android_Canvas :: struct {
	color:    [2]int,  // last ARGB set on the fill / stroke Paint ..
	color_ok: [2]bool, // .. and whether it is known
	width:    f32,     // last stroke width
	width_ok: bool,
	typeface: jobject, // last text state on the fill Paint
	size:     f32,
	spacing:  f32,     // letter spacing, em
	ascent:   f32,
	descent:  f32,
	text_ok:  bool,
	rect:     jobject, // a RectF global ref that _draw_image reuses
}

// MotionEvent.getActionMasked values.
@(private) ANDROID_ACTION_DOWN   :: 0
@(private) ANDROID_ACTION_UP     :: 1
@(private) ANDROID_ACTION_MOVE   :: 2
@(private) ANDROID_ACTION_CANCEL :: 3

@(private)
_canvas_init :: proc(h: ^Canvas_State) {
	env := g_android.env

	v := nv_canvas_view_new(env, g_android.activity, i64(uintptr(h)), h.canvas.on_key != nil, canvas_passive(h.canvas))

	fill := paint_new(env, ANDROID_ANTI_ALIAS_FLAG)
	stroke := paint_new(env, ANDROID_ANTI_ALIAS_FLAG)
	style := paint_style_value_of(env, "STROKE")
	paint_set_style(env, stroke, style)

	h.root = View(android_own_ref(env, v))
	h.view = rawptr(h.root)
	h.fill = rawptr(android_own_ref(env, fill))
	h.stroke = rawptr(android_own_ref(env, stroke))
	c := scope_new_in(Android_Canvas)
	h.extra = c
	rect := rect_f_new(env, 0, 0, 0, 0)
	c.rect = android_own_ref(env, rect)
	if h.canvas.gles {
		under := nv_gles_view_new(env, g_android.activity, v)
		h.root = View(android_own_ref(env, under))
		scope_on_dispose(proc(data: rawptr) { nv_gles_view_release(g_android.env, jobject(data)) }, rawptr(h.root))
		jni_delete_local_ref(env, under)
	}
	jni_delete_local_ref(env, rect)
	jni_delete_local_ref(env, style)
	jni_delete_local_ref(env, stroke)
	jni_delete_local_ref(env, fill)
	jni_delete_local_ref(env, v)
}

@(private)
_canvas_redraw :: proc(h: ^Canvas_State) {
	nv_canvas_view_redraw(g_android.env, jobject(h.view), f32(h.canvas.frame_rate))
}

@(private)
android_density :: proc "contextless" () -> f64 {
	android_dp(1) // reads the density on first use
	return f64(g_android.density)
}

// Paint with `color` as ARGB, and the stroke width for the stroke Paint; each is set only when
// it differs from what the Paint already has.
@(private)
paint :: proc "contextless" (p: ^Painter, color: Color, stroke := false, width: f64 = 0) -> jobject {
	env := g_android.env
	obj := jobject(stroke ? p.h.stroke : p.h.fill)
	c := (^Android_Canvas)(p.h.extra)
	i := stroke ? 1 : 0
	if argb := android_argb(color); !c.color_ok[i] || c.color[i] != argb {
		paint_set_color(env, obj, argb)
		c.color[i], c.color_ok[i] = argb, true
	}
	if w := f32(width); stroke && (!c.width_ok || c.width != w) {
		paint_set_stroke_width(env, obj, w)
		c.width, c.width_ok = w, true
	}
	return obj
}

@(private)
_fill_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	canvas_draw_rect(g_android.env, jobject(p.native), f32(x), f32(y), f32(x + w), f32(y + h), paint(p, color))
}

@(private)
_stroke_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	canvas_draw_rect(g_android.env, jobject(p.native), f32(x), f32(y), f32(x + w), f32(y + h), paint(p, color, true, width))
}

@(private)
_draw_line :: proc(p: ^Painter, x0, y0, x1, y1: f64, color: Color, width: f64) {
	canvas_draw_line(g_android.env, jobject(p.native), f32(x0), f32(y0), f32(x1), f32(y1), paint(p, color, true, width))
}

@(private)
_fill_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	canvas_draw_oval(g_android.env, jobject(p.native), f32(x), f32(y), f32(x + w), f32(y + h), paint(p, color))
}

@(private)
_stroke_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	canvas_draw_oval(g_android.env, jobject(p.native), f32(x), f32(y), f32(x + w), f32(y + h), paint(p, color, true, width))
}

@(private)
_stroke_arc :: proc(p: ^Painter, cx, cy, radius, start, sweep: f64, color: Color, width: f64) {
	l, t, r, b := f32(cx - radius), f32(cy - radius), f32(cx + radius), f32(cy + radius)
	canvas_draw_arc(g_android.env, jobject(p.native), l, t, r, b, f32(start), f32(sweep), false, paint(p, color, true, width))
}

// drawText takes the baseline; ascent() is negative, so baseline = top - ascent. The size and
// typeface (the style's, from android_style_typeface: a cached global ref, so the same style
// gives the same object) go on the shared fill Paint when they differ from the last text drawn;
// setTypeface returns the previous Typeface, a local ref to drop.
@(private)
_draw_text :: proc(p: ^Painter, text: string, x, y: f64, style: Text_Style) {
	pt := text_paint(p, style)
	c := (^Android_Canvas)(p.h.extra)
	baseline, _ := text_line_box(f64(-c.ascent), f64(c.descent), style)
	canvas_draw_text(g_android.env, jobject(p.native), text, f32(x), f32(y + baseline), pt)
}

// Canvas.save, translate and rotate (degrees) around it, then restore.
@(private)
_draw_text_rotated :: proc(p: ^Painter, text: string, x, y, angle: f64, style: Text_Style) {
	env := g_android.env
	cv := jobject(p.native)
	canvas_save(env, cv)
	canvas_translate(env, cv, f32(x), f32(y))
	canvas_rotate(env, cv, f32(angle * 180 / math.PI))
	_draw_text(p, text, 0, 0, style)
	canvas_restore(env, cv)
}

// The fill Paint's advance for `text`; the line box is ascent (negative) to descent, or the line
// height's.
@(private)
_measure_text :: proc(p: ^Painter, text: string, style: Text_Style) -> (width, height: f64) {
	pt := text_paint(p, style)
	c := (^Android_Canvas)(p.h.extra)
	_, height = text_line_box(f64(-c.ascent), f64(c.descent), style)
	return android_spaced_width(paint_measure_text(g_android.env, pt, text), text, style), height
}

// Paint spaces between characters only: the spacing after the last is added, as elsewhere.
@(private)
android_spaced_width :: proc "contextless" (w: f32, text: string, style: Text_Style) -> f64 {
	return f64(w) + (text != "" ? style.letter_spacing : 0)
}

// The same on one Paint kept for the process, set up like a canvas's fill Paint.
@(private)
_text_size :: proc(text: string, style: Text_Style) -> (width, height: f64) {
	@(static) s: struct { paint, typeface: jobject, size, spacing, ascent, descent: f32 }
	env := g_android.env
	if s.paint == nil {
		pt := paint_new(env, ANDROID_ANTI_ALIAS_FLAG)
		s.paint = jni_new_global_ref(env, pt)
		jni_delete_local_ref(env, pt)
	}
	tf := android_style_typeface(env, style, false)
	if size := f32(style.size); style.font != nil || tf != s.typeface || size != s.size { // a loaded font's ref may be a freed one's
		paint_set_text_size(env, s.paint, size)
		if old := paint_set_typeface(env, s.paint, tf); old != nil do jni_delete_local_ref(env, old)
		s.typeface, s.size = tf, size
		s.ascent, s.descent = paint_ascent(env, s.paint), paint_descent(env, s.paint)
	}
	if em := text_em_spacing(style); em != s.spacing {
		paint_set_letter_spacing(env, s.paint, em)
		s.spacing = em
	}
	_, height = text_line_box(f64(-s.ascent), f64(s.descent), style)
	return android_spaced_width(paint_measure_text(env, s.paint, text), text, style), height
}

// Letter spacing in ems, as Paint and TextView take it.
@(private)
text_em_spacing :: proc "contextless" (s: Text_Style) -> f32 {
	return s.size > 0 ? f32(s.letter_spacing / s.size) : 0
}

// The fill Paint in the style's color, size and typeface.
@(private)
text_paint :: proc(p: ^Painter, style: Text_Style) -> jobject {
	env := g_android.env
	c := (^Android_Canvas)(p.h.extra)
	pt := paint(p, style.color)
	tf := android_style_typeface(env, style, false)
	if !c.text_ok do c.spacing = max(f32) // unknown: the frame's first text sets it
	if size := f32(style.size); !c.text_ok || tf != c.typeface || size != c.size {
		paint_set_text_size(env, pt, size)
		if old := paint_set_typeface(env, pt, tf); old != nil do jni_delete_local_ref(env, old)
		c.typeface, c.size, c.text_ok = tf, size, true
		c.ascent, c.descent = paint_ascent(env, pt), paint_descent(env, pt)
	}
	if em := text_em_spacing(style); em != c.spacing {
		paint_set_letter_spacing(env, pt, em)
		c.spacing = em
	}
	return pt
}

@(export, link_name="Java_nv_NvCanvasView_nativeOnDraw")
jni_canvas_on_draw :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, canvas: jobject, width, height: jint) {
	h := (^Canvas_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	callback_enter() // keeps h alive when on_draw pops its page
	defer callback_exit()
	c := (^Android_Canvas)(h.extra)
	c.color_ok, c.width_ok, c.text_ok = {}, false, false // forget the Paints' state every frame
	d := android_density()
	canvas_scale(env, canvas, f32(d), f32(d))
	gles := h.canvas.gles && nv_gles_view_begin(env, jobject(h.root))
	if gles && gl.loaded_gles_up_to == {} do gl.load_gles_up_to(3, 0, egl.gl_set_proc_address)
	canvas_draw_notify(h, rawptr(canvas), f64(width) / d, f64(height) / d)
	if gles do nv_gles_view_end(env, jobject(h.root))
}

// KeyEvent's META_SHIFT_ON, META_ALT_ON, META_CTRL_ON, META_META_ON.
@(private)
canvas_mods :: proc "contextless" (meta: jint) -> Modifiers {
	m: Modifiers
	if meta & 0x1 != 0 do m += {.Shift}
	if meta & 0x2 != 0 do m += {.Alt}
	if meta & 0x1000 != 0 do m += {.Ctrl}
	if meta & 0x10000 != 0 do m += {.Cmd}
	return m
}

@(export, link_name="Java_nv_NvCanvasView_nativeOnTouch")
jni_canvas_on_touch :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, action: jint, x, y: f32, meta: jint) {
	h := (^Canvas_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	kind: Pointer
	switch action {
	case ANDROID_ACTION_DOWN:                     kind = .Down
	case ANDROID_ACTION_MOVE:                     kind = .Move
	case ANDROID_ACTION_UP:                       kind = .Up
	case ANDROID_ACTION_CANCEL:                   kind = .Cancel
	case: return
	}
	d := android_density()
	canvas_pointer_notify(h, kind, f64(x) / d, f64(y) / d, canvas_mods(meta))
}

// ScaleGestureDetector: phase 0 begin, 1 scale, 2 end; the scales and the turn (degrees) since the
// begin, the focus in px.
@(export, link_name="Java_nv_NvCanvasView_nativeOnScale")
jni_canvas_on_scale :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, phase: jint, scale, vscale, fx, fy, rotation: f32) {
	h := (^Canvas_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	kind := phase == 0 ? Pointer.Down : (phase == 1 ? Pointer.Move : Pointer.Up)
	d := android_density()
	canvas_scale_notify(h, kind, f64(scale), f64(vscale), f64(fx) / d, f64(fy) / d, rotation = f64(rotation))
}

// A mouse wheel (MotionEvent.ACTION_SCROLL): AXIS_VSCROLL is positive towards the top, AXIS_HSCROLL
// towards the right, in notches. False without on_scroll, so the view passes it on.
@(export, link_name="Java_nv_NvCanvasView_nativeOnScroll")
jni_canvas_on_scroll :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, h_axis, v_axis, x, y: f32, meta: jint) -> jboolean {
	h := (^Canvas_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	if h.canvas.on_scroll == nil do return 0
	d := android_density()
	canvas_scroll_notify(h, f64(h_axis) * SCROLL_LINE, -f64(v_axis) * SCROLL_LINE, {f64(x) / d, f64(y) / d, true, false}, canvas_mods(meta))
	return 1
}

@(private)
_canvas_focus :: proc(h: ^Canvas_State) {
	nv_canvas_view_focus(g_android.env, jobject(h.view)) // once attached, if it isn't yet
}

// KeyEvent's KEYCODE_* values.
@(private)
canvas_keycode :: proc "contextless" (code: jint) -> (Key, bool) {
	switch code {
	case 21:      return .Left, true
	case 22:      return .Right, true
	case 19:      return .Up, true
	case 20:      return .Down, true
	case 111:     return .Escape, true
	case 66, 160: return .Enter, true
	case 61:      return .Tab, true
	case 62:      return .Space, true
	case 92:      return .Page_Up, true
	case 93:      return .Page_Down, true
	case 122:     return .Home, true
	case 123:     return .End, true
	}
	return {}, false
}

// onKeyDown / onKeyUp of a canvas with on_key; false leaves the key to the view.
@(export, link_name="Java_nv_NvCanvasView_nativeOnKey")
jni_canvas_on_key :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, code: jint, down: jboolean, meta: jint) -> jboolean {
	h := (^Canvas_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	k, ok := canvas_keycode(code)
	return jboolean(ok && canvas_key_notify(h, k, down != 0, canvas_mods(meta)))
}

@(export, link_name="Java_nv_NvCanvasView_nativeOnKeyBlur")
jni_canvas_on_key_blur :: proc "c" (env: JNI_Env, _: jclass, handle: jlong) {
	h := (^Canvas_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	canvas_key_blur(h)
}

// The float[] _stroke_polyline and _fill_polygon hand to Java: a global ref grown on demand (UI
// thread only).
@(private) g_android_points: struct {
	arr: jobject,
	cap: int,
}

// The points as x0, y0, x1, y1, .. in the shared float[] (one region copy); nil when it can't grow.
@(private = "file")
android_points :: proc(env: JNI_Env, points: [][2]f64) -> (arr: jobject, n: int) {
	n = len(points) * 2
	buf := make([]f32, n, context.temp_allocator)
	for pt, i in points do buf[2 * i], buf[2 * i + 1] = f32(pt.x), f32(pt.y)
	pts := &g_android_points
	if pts.cap < n {
		c := max(n, 2 * pts.cap, 256)
		if pts.arr != nil do jni_delete_global_ref(env, pts.arr)
		pts.arr, pts.cap = nil, 0
		local := jni_float_array(env, c)
		if local == nil {
			jni_check(env)
			return nil, 0
		}
		pts.arr, pts.cap = jni_new_global_ref(env, local), c
		jni_delete_local_ref(env, local)
	}
	jni_set_floats(env, pts.arr, buf)
	return pts.arr, n
}

// One call: NvCanvasView.strokePolyline draws them as one reused Path with round joins on the
// stroke Paint, whose join it puts back.
@(private)
_stroke_polyline :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	env := g_android.env
	arr, n := android_points(env, points)
	if arr == nil do return
	nv_canvas_view_stroke_polyline(env, jobject(p.native), arr, n, paint(p, color, true, width))
}

// NvCanvasView.fillPolygon: the reused Path closed, on the fill Paint (non-zero winding).
@(private)
_fill_polygon :: proc(p: ^Painter, points: [][2]f64, color: Color) {
	env := g_android.env
	arr, n := android_points(env, points)
	if arr == nil do return
	nv_canvas_view_fill_polygon(env, jobject(p.native), arr, n, paint(p, color))
}

// Canvas.save + clipRect / restore; the Paints are not canvas state, so their cache holds.
@(private)
_clip_push :: proc(p: ^Painter, x, y, w, h: f64) {
	env := g_android.env
	canvas_save(env, jobject(p.native))
	canvas_clip_rect(env, jobject(p.native), f32(x), f32(y), f32(x + w), f32(y + h))
}

@(private)
_clip_pop :: proc(p: ^Painter) {
	canvas_restore(g_android.env, jobject(p.native))
}

// Canvas.save + rotate (degrees) and scale about the point / restore, like the clips.
@(private)
_transform_push :: proc(p: ^Painter, cx, cy, angle: f64, sx: f64 = 1, sy: f64 = 1) {
	env := g_android.env
	cv := jobject(p.native)
	canvas_save(env, cv)
	canvas_translate(env, cv, f32(cx), f32(cy))
	if sx != 1 || sy != 1 do canvas_scale(env, cv, f32(sx), f32(sy))
	canvas_rotate(env, cv, f32(angle * 180 / math.PI))
	canvas_translate(env, cv, f32(-cx), f32(-cy))
}

@(private)
_transform_pop :: proc(p: ^Painter) {
	canvas_restore(g_android.env, jobject(p.native))
}

// Canvas.saveLayerAlpha over the clip (a layer is bounded by it) / restore.
@(private)
_alpha_push :: proc(p: ^Painter, alpha: f32) {
	canvas_save_layer_alpha(g_android.env, jobject(p.native), -1e6, -1e6, 1e6, 1e6, int(alpha * 255 + 0.5))
}

@(private)
_alpha_pop :: proc(p: ^Painter, _: f32) {
	canvas_restore(g_android.env, jobject(p.native))
}

// A Canvas over a mutable ARGB_8888 Bitmap, with the stand-in canvas's own fill and stroke Paints,
// unscaled (a unit a pixel); the pixels read back through AndroidBitmap_lockPixels (R, G, B, A in
// memory, premultiplied).
@(private)
_render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool {
	env := g_android.env
	config := bitmap_config_value_of(env, "ARGB_8888")
	bmp := bitmap_create_bitmap(env, width, height, config)
	jni_delete_local_ref(env, config)
	if bmp == nil do return false
	defer {
		bitmap_recycle(env, bmp)
		jni_delete_local_ref(env, bmp)
	}
	cv := canvas_new(env, bmp)
	if cv == nil do return false
	defer jni_delete_local_ref(env, cv)
	fill := paint_new(env, ANDROID_ANTI_ALIAS_FLAG)
	stroke := paint_new(env, ANDROID_ANTI_ALIAS_FLAG)
	style := paint_style_value_of(env, "STROKE")
	paint_set_style(env, stroke, style)
	jni_delete_local_ref(env, style)
	rect := rect_f_new(env, 0, 0, 0, 0)
	defer {
		jni_delete_local_ref(env, rect)
		jni_delete_local_ref(env, stroke)
		jni_delete_local_ref(env, fill)
	}
	c := Android_Canvas{rect = rect}
	h := Canvas_State{fill = rawptr(fill), stroke = rawptr(stroke), extra = &c, ctx = context}
	p := Painter{h = &h, native = rawptr(cv)}
	offscreen_draw(&p, draw, user)
	info: Android_Bitmap_Info
	if AndroidBitmap_getInfo(env, bmp, &info) != 0 do return false
	src: rawptr
	if AndroidBitmap_lockPixels(env, bmp, &src) != 0 do return false
	defer AndroidBitmap_unlockPixels(env, bmp)
	if src == nil do return false
	for y in 0 ..< height {
		copy(out[y * width * 4:][:width * 4], ([^]u8)(src)[y * int(info.stride):][:width * 4])
	}
	offscreen_unpremultiply(out)
	return true
}
