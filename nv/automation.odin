#+private
package nv

// Automation's internals: the registry of widgets and tags, the draw recording and the backend
// procs (the public API is at the end of nv.odin).

import "base:runtime"
import "core:math"
import "core:strings"
import "core:time"

Auto_Backend :: struct {
	window:     proc() -> [4]f64,                     // the window's rect: 0, 0, width, height
	rect:       proc(v: View) -> (r: [4]f64, shown: bool), // in window points; shown: on screen, not hidden
	hit:        proc(x, y: f64, click: bool) -> View, // the deepest native view at a window point; click: the one a click reaches
	within:     proc(inner, outer: View) -> bool,     // inner is outer's descendant
	parent:     proc(v: View) -> View,
	chrome:     proc(out: ^[dynamic]Auto_Element, allocator: runtime.Allocator),
	chrome_tap: proc(v: View) -> bool,                // v is a bar button: clicked
	focused:    proc() -> View,                       // an Input's field (or root) with the keyboard focus
	png:        proc(scale: f64, allocator: runtime.Allocator) -> ([]u8, int, int, bool),
}

AUTO_BACKEND :: Auto_Backend{
	window     = _auto_window,
	rect       = _auto_rect,
	hit        = _auto_hit,
	within     = _auto_within,
	parent     = _auto_parent,
	chrome     = _auto_chrome,
	chrome_tap = _auto_chrome_tap,
	focused    = _auto_focused,
	png        = _auto_png,
}

g_auto_backend := AUTO_BACKEND

Auto_Widget_Kind :: enum u8 { Label, Button, Input, Canvas, Toggle, Select, Slider, Segmented, Container, Scroll }

Auto_Widget :: struct {
	kind:        Auto_Widget_Kind,
	ptr:         rawptr,
	root, inner: View, // inner: a button's control, an input's field
	serial:      int,  // tells a new widget at a freed one's address apart
}

Auto_Tag :: struct {
	view:                View,
	type, key, tooltip:  string, // nv_heap: a later view_set_auto replaces them from any scope
}

// What a canvas's last draw recorded: the items and their strings, reused by the next draw.
Auto_Canvas :: struct {
	items:    [dynamic]Auto_Item,
	text:     [dynamic]u8,
	// The web's semantics mirror (semantics_web.odin): a hash of what it shows, a hash of the last
	// draw's scroll offsets, and when they last moved ({} = settled, no timer pending).
	mirrored: u64,
	scrolled: u64,
	moved:    time.Tick,
}

Auto_Item :: struct {
	kind:   Auto_Kind,
	value:  Auto_Value,
	scroll: Auto_Scroll,
	rect:   [4]f64,     // canvas points, after the transforms, inside the clip
	whole:  [4]f64,     // rect before the clip
	strs:   [5][2]i32,  // type, key, tooltip, text, link: offset and length in Auto_Canvas.text
	style:  Text_Style, // .Text: as drawn
}

// The transform and clip of a pushed level during a canvas draw (g_frames).
Auto_Frame :: struct {
	m:    [6]f64, // a b c d tx ty: (x, y) → (a x + c y + tx, b x + d y + ty)
	clip: [4]f64,
}

g_auto: struct {
	on:      bool,
	widgets: [dynamic]Auto_Widget,
	tags:    [dynamic]^Auto_Tag,
	// The draw being recorded: its canvas's list (the frames are g_frames).
	canvas:  ^Auto_Canvas,
	serial:  int,
}

Auto_Drag :: struct {
	h:              ^Canvas_State,
	sh:             ^Scroll_State, // instead of h: its offset follows the finger, from `from`
	from:           f64,
	serial:         int, // its Auto_Widget's
	x, y, dx, dy:   f64,
	steps, done:    int,
	interval:       int,
	scroll:         bool,
}

append_auto :: proc(a: ^[dynamic]$T, v: T) {
	if a.allocator.procedure == nil do a.allocator = nv_heap()
	append(a, v)
}

// Called by the *_create procs, after the backend's init.
auto_register :: proc(kind: Auto_Widget_Kind, ptr: rawptr, root: View, inner: View = nil) {
	if !g_auto.on do return
	if kind == .Canvas {
		c := new(Auto_Canvas, nv_heap())
		c.items.allocator = nv_heap()
		c.text.allocator = nv_heap()
		(^Canvas_State)(ptr).auto = c
	}
	g_auto.serial += 1
	append_auto(&g_auto.widgets, Auto_Widget{kind, ptr, root, inner, g_auto.serial})
	scope_on_dispose(auto_widget_dispose, ptr)
}

// Disposers run newest first, so the widget is near the end.
auto_widget_dispose :: proc(data: rawptr) {
	#reverse for w, i in g_auto.widgets do if w.ptr == data {
		if w.kind == .Canvas do auto_canvas_free((^Canvas_State)(data))
		ordered_remove(&g_auto.widgets, i)
		return
	}
}

auto_canvas_free :: proc(h: ^Canvas_State) {
	c := h.auto
	if c == nil do return
	if g_auto.canvas == c do g_auto.canvas = nil
	delete(c.items)
	delete(c.text)
	free(c, nv_heap())
	h.auto = nil
}

auto_tag_dispose :: proc(data: rawptr) {
	t := (^Auto_Tag)(data)
	delete(t.type, nv_heap())
	delete(t.key, nv_heap())
	delete(t.tooltip, nv_heap())
	#reverse for x, i in g_auto.tags do if x == t {
		ordered_remove(&g_auto.tags, i)
		return
	}
}

auto_tag_set :: proc(dst: ^string, s: string) {
	if dst^ == s do return
	delete(dst^, nv_heap())
	dst^ = strings.clone(s, nv_heap())
}

auto_widget_of :: proc(v: View) -> (Auto_Widget, bool) {
	if v == nil do return {}, false
	#reverse for w in g_auto.widgets do if v == w.root || v == w.inner do return w, true
	return {}, false
}

// The widget a native view is in: the view's nearest registered ancestor (or itself).
auto_widget_above :: proc(v: View) -> (Auto_Widget, bool) {
	for v := v; v != nil; v = g_auto_backend.parent(v) {
		if w, ok := auto_widget_of(v); ok do return w, true
	}
	return {}, false
}

// The nearest Scroll around a native view (or the view itself).
auto_scroll_above :: proc(v: View) -> (Auto_Widget, bool) {
	for v := v; v != nil; v = g_auto_backend.parent(v) {
		if w, ok := auto_widget_of(v); ok && w.kind == .Scroll do return w, true
	}
	return {}, false
}

auto_registered :: proc(ptr: rawptr, serial: int) -> bool {
	for w in g_auto.widgets do if w.ptr == ptr && w.serial == serial do return true
	return false
}

auto_drag_step :: proc(data: rawptr) {
	d := (^Auto_Drag)(data)
	if !auto_registered(d.sh != nil ? rawptr(d.sh) : rawptr(d.h), d.serial) || (d.sh != nil && !scope_live(d.sh.scope)) { // its page went meanwhile
		free(d, nv_heap())
		return
	}
	sx, sy := d.dx / f64(d.steps), d.dy / f64(d.steps)
	d.done += 1
	if d.sh != nil {
		// A drag upwards shows what is below.
		d.sh.offset = d.from - sy * f64(d.done)
		scroll_apply_offset(d.sh)
	} else if d.scroll {
		// The content follows the finger: a drag upwards shows what is below.
		canvas_scroll_notify(d.h, -sx, -sy, {d.x, d.y, true, true})
	} else {
		canvas_pointer_notify(d.h, .Move, d.x + sx * f64(d.done), d.y + sy * f64(d.done))
	}
	if d.done < d.steps {
		post_after_as(d.interval, auto_drag_step, d, "")
		return
	}
	if d.sh == nil && !d.scroll do canvas_pointer_notify(d.h, .Up, d.x + d.dx, d.y + d.dy)
	free(d, nv_heap())
}

// The view's rect cut to the window and to every Scroll around it, and uncut; shown when it is on
// screen and some of it is in view (native views don't clip to the Scroll's viewport here).
auto_shown :: proc(v: View, win: [4]f64) -> (cut, whole: [4]f64, shown: bool) {
	r, on := g_auto_backend.rect(v)
	if !on do return {}, {}, false
	cut = auto_intersect(r, win)
	for w in g_auto.widgets do if w.kind == .Scroll && w.root != v && g_auto_backend.within(v, w.root) {
		if sr, ok := g_auto_backend.rect(w.root); ok do cut = auto_intersect(cut, sr)
	}
	return cut, r, cut[2] > 0 && cut[3] > 0
}

auto_intersect :: proc "contextless" (a, b: [4]f64) -> [4]f64 {
	x0, y0 := max(a[0], b[0]), max(a[1], b[1])
	x1, y1 := min(a[0] + a[2], b[0] + b[2]), min(a[1] + a[3], b[1] + b[3])
	return {x0, y0, max(0, x1 - x0), max(0, y1 - y0)}
}

auto_inside :: proc "contextless" (x, y: f64, r: [4]f64) -> bool {
	return x >= r[0] && y >= r[1] && x < r[0] + r[2] && y < r[1] + r[3]
}

auto_covers :: proc "contextless" (outer, inner: [4]f64) -> bool {
	return outer[0] <= inner[0] + 0.5 && outer[1] <= inner[1] + 0.5 && outer[0] + outer[2] >= inner[0] + inner[2] - 0.5 && outer[1] + outer[3] >= inner[1] + inner[3] - 0.5
}

auto_str :: proc(c: ^Auto_Canvas, s: [2]i32, allocator: runtime.Allocator) -> string {
	if s[1] == 0 do return ""
	return strings.clone(string(c.text[s[0]:s[0] + s[1]]), allocator)
}

// ---- recording a draw (canvas_draw_notify, the draw procs) ----

// Starts recording h's draw (inside tip_draw_begin's frames); false for a nested draw or a canvas
// that isn't registered.
auto_draw_begin :: proc(h: ^Canvas_State) -> bool {
	c := h.auto
	if g_auto.canvas != nil || c == nil || g_frames.h != h do return false
	clear(&c.items)
	clear(&c.text)
	g_auto.canvas = c
	return true
}

// clip_push's level (after p.clips counted it): the clip is the rect's bounding box under the
// transform.
frame_push_clip :: proc(p: ^Painter, x, y, w, h: f64) {
	if p.h != g_frames.h do return
	top := g_frames.f[p.clips - 1]
	g_frames.f[p.clips] = {m = top.m, clip = auto_intersect(auto_bounds(top.m, {x, y, w, h}), top.clip)}
}

// alpha_push's level: the frame stays.
frame_push_alpha :: proc(p: ^Painter) {
	if p.h != g_frames.h do return
	g_frames.f[p.clips] = g_frames.f[p.clips - 1]
}

// transform_push's level.
frame_push_turn :: proc(p: ^Painter, cx, cy, angle, sx, sy: f64) {
	if p.h != g_frames.h do return
	top := g_frames.f[p.clips - 1]
	g_frames.f[p.clips] = {m = auto_mul(top.m, auto_turn(cx, cy, angle, sx, sy)), clip = top.clip}
}

// p → c + R(S(p − c)).
auto_turn :: proc "contextless" (cx, cy, angle, sx, sy: f64) -> [6]f64 {
	co, si := math.cos(angle), math.sin(angle)
	l := [6]f64{co * sx, si * sx, -si * sy, co * sy, 0, 0}
	l[4] = cx - (l[0] * cx + l[2] * cy)
	l[5] = cy - (l[1] * cx + l[3] * cy)
	return l
}

// m ∘ l: l applied first.
auto_mul :: proc "contextless" (m, l: [6]f64) -> [6]f64 {
	return {
		m[0] * l[0] + m[2] * l[1], m[1] * l[0] + m[3] * l[1],
		m[0] * l[2] + m[2] * l[3], m[1] * l[2] + m[3] * l[3],
		m[0] * l[4] + m[2] * l[5] + m[4], m[1] * l[4] + m[3] * l[5] + m[5],
	}
}

// The bounding box of a rect under m.
auto_bounds :: proc "contextless" (m: [6]f64, r: [4]f64) -> [4]f64 {
	xs := [4]f64{r[0], r[0] + r[2], r[0], r[0] + r[2]}
	ys := [4]f64{r[1], r[1], r[1] + r[3], r[1] + r[3]}
	x0, y0, x1, y1 := max(f64), max(f64), min(f64), min(f64)
	for i in 0 ..< 4 {
		x := m[0] * xs[i] + m[2] * ys[i] + m[4]
		y := m[1] * xs[i] + m[3] * ys[i] + m[5]
		x0, y0, x1, y1 = min(x0, x), min(y0, y), max(x1, x), max(y1, y)
	}
	return {x0, y0, x1 - x0, y1 - y0}
}

auto_record :: proc(p: ^Painter, kind: Auto_Kind, r: [4]f64, type, key, tooltip, text: string, value := Auto_Value.None, scroll := Auto_Scroll{}, angle: f64 = 0, link := "", style := Text_Style{}) {
	c := g_auto.canvas
	if c == nil || p.h.auto != c do return
	f := g_frames.f[p.clips]
	m := angle == 0 ? f.m : auto_mul(f.m, auto_turn(r[0], r[1], angle, 1, 1)) // draw_text_rotated: about its top-left
	whole := auto_bounds(m, r)
	box := auto_intersect(whole, f.clip)
	if box[2] <= 0 || box[3] <= 0 do return
	it := Auto_Item{kind = kind, value = value, scroll = scroll, rect = box, whole = whole, style = style}
	for s, i in ([5]string{type, key, tooltip, text, link}) {
		it.strs[i] = {i32(len(c.text)), i32(len(s))}
		append(&c.text, s)
	}
	append(&c.items, it)
}

// draw_text's record: its line box.
auto_text :: proc(p: ^Painter, text: string, x, y: f64, s: Text_Style, angle: f64 = 0) {
	if p.h.auto != g_auto.canvas || len(strings.trim_space(text)) == 0 do return
	if p.h.auto.moved != {} do return // web: a scroll settles, the mirror waits and its redraw records the text
	w, h := measure_text(p, text, s)
	auto_record(p, .Text, {x, y, w, h}, "", "", "", text, angle = angle, style = s)
}
