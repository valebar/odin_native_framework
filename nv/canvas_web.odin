#+build js
#+private
package nv

// Web canvas backend: a <canvas> filling its view (which has no size from it), at the device pixel
// ratio and redrawn whole by nv.js: at once on a resize, else on the next animation frame. A
// canvas_redraw from inside on_draw asks for the next frame, which is how a canvas animates (the
// Bench, Progress) at the display rate; a canvas that isn't shown (a page below, a hidden tab) is
// drawn when it shows again. The draw procs paint on the canvas being drawn (nv.js's `cur`), so
// Painter.native is unused; nv.js skips the colour, line width and font a call repeats (and forgets
// them at a clip_pop, whose restore brings back the state saved at its clip_push).

@(private)
_canvas_init :: proc(h: ^Canvas_State) {
	view := js_canvas_create(h, h.canvas.on_key != nil)
	if canvas_passive(h.canvas) do js_style(view, "pointer-events", "none")
	scope_on_dispose(web_release, rawptr(uintptr(view)))
	h.root = web_view(view)
	h.view = rawptr(uintptr(view))
}

@(private)
_canvas_redraw :: proc(h: ^Canvas_State) {
	js_canvas_redraw(Web_Id(uintptr(h.view)))
}

// Focused once it is in the document (nv.js).
@(private)
_canvas_focus :: proc(h: ^Canvas_State) {
	js_canvas_focus(Web_Id(uintptr(h.view)))
}

@(private)
_fill_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	js_fill_rect(x, y, w, h, color_argb(color))
}

@(private)
_stroke_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	js_stroke_rect(x, y, w, h, color_argb(color), width)
}

@(private)
_draw_line :: proc(p: ^Painter, x0, y0, x1, y1: f64, color: Color, width: f64) {
	js_line(x0, y0, x1, y1, color_argb(color), width)
}

@(private)
_fill_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	js_fill_ellipse(x, y, w, h, color_argb(color))
}

@(private)
_stroke_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	js_stroke_ellipse(x, y, w, h, color_argb(color), width)
}

@(private)
_stroke_arc :: proc(p: ^Painter, cx, cy, radius, start, sweep: f64, color: Color, width: f64) {
	js_arc(cx, cy, radius, start, sweep, color_argb(color), width)
}

// The system font, or a loaded face with its own weight and slant unless the style sets them.
@(private)
_draw_text :: proc(p: ^Painter, text: string, x, y: f64, style: Text_Style) {
	weight, italic, font := web_text_font(style)
	js_draw_text(text, x, y, style.size, weight, italic, font, color_argb(style.color), style.letter_spacing, style.line_height * style.size)
}

@(private)
_draw_text_rotated :: proc(p: ^Painter, text: string, x, y, angle: f64, style: Text_Style) {
	weight, italic, font := web_text_font(style)
	js_draw_text_rotated(text, x, y, angle, style.size, weight, italic, font, color_argb(style.color), style.letter_spacing, style.line_height * style.size)
}

// measureText's advance (letterSpacing included); the line box is the font's ascent and descent
// (fontBoundingBox), or the line height's.
@(private)
_measure_text :: proc(p: ^Painter, text: string, style: Text_Style) -> (width, height: f64) {
	return _text_size(text, style)
}

@(private)
_text_size :: proc(text: string, style: Text_Style) -> (width, height: f64) {
	weight, italic, font := web_text_font(style)
	width = js_measure_text(text, style.size, weight, italic, font, style.letter_spacing)
	if style.line_height > 0 do return width, style.line_height * style.size
	return width, js_text_height(style.size, weight, italic, font)
}

@(private)
web_text_font :: proc(style: Text_Style) -> (weight: i32, italic: b32, font: i32) {
	w := web_weight(text_weight(style.weight, false))
	it := style.italic
	if f := style.font; f != nil {
		font = i32(uintptr(f.native))
		it ||= f.italic
		if style.weight == .Default do w = f.weight
	}
	return i32(w), b32(it), font
}

@(private)
_draw_image :: proc(p: ^Painter, b: ^Bitmap, x, y, w, h: f64, smooth: bool, alpha: f32) {
	js_draw_image(i32(uintptr(b.native)), x, y, w, h, b32(smooth), alpha)
}

// nv.js reads the points through a fresh view of wasm memory.
@(private)
_stroke_polyline :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	js_polyline(raw_data(points), i32(len(points)), color_argb(color), width)
}

// One path for every segment (nv.js's js_lines).
@(private)
_draw_lines_web :: proc(p: ^Painter, segments: [][4]f64, color: Color, width: f64) {
	if len(segments) == 0 do return
	js_lines(raw_data(segments), i32(len(segments)), color_argb(color), width)
}

@(private)
_fill_polygon :: proc(p: ^Painter, points: [][2]f64, color: Color) {
	js_fill_polygon(raw_data(points), i32(len(points)), color_argb(color))
}

@(private)
_clip_push :: proc(p: ^Painter, x, y, w, h: f64) {
	js_clip_push(x, y, w, h)
}

@(private)
_clip_pop :: proc(p: ^Painter) {
	js_clip_pop()
}

// ctx.save + the turn and scale; popped by the same restore as a clip.
@(private)
_transform_push :: proc(p: ^Painter, cx, cy, angle: f64, sx: f64 = 1, sy: f64 = 1) {
	js_transform_push(cx, cy, angle, sx, sy)
}

@(private)
_transform_pop :: proc(p: ^Painter) {
	js_clip_pop()
}

// ctx.save + globalAlpha multiplied: each shape fades on its own (no layer).
@(private)
_alpha_push :: proc(p: ^Painter, alpha: f32) {
	js_alpha_push(alpha)
}

@(private)
_alpha_pop :: proc(p: ^Painter, _: f32) {
	js_clip_pop()
}

// A detached <canvas>, a unit a pixel, that the draw imports paint on; getImageData reads it back
// (false once a cross-origin bitmap_fetch picture tainted it).
@(private)
_render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool {
	if !js_offscreen_begin(i32(width), i32(height)) do return false
	p: Painter
	offscreen_draw(&p, draw, user)
	return bool(js_offscreen_end(raw_data(out)))
}
