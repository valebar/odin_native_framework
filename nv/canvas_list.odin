package nv

// Flutter's ListView drawn on one canvas, for lists whose rows the app draws itself (a native list's
// rows are views; GTK re-rasterizes a cairo canvas's recording on every window draw, hence `gpu`).
// The wheel and a drag scroll it, a press highlights what it is on and a release on the same thing
// taps it, a long press fires once, a press first closes the owner's dialog or menu (showDialog's
// barrier) and does nothing else, the thumb shows whenever it scrolls (Scrollbar(thumbVisibility:
// true)), and a pull past the top can refresh (RefreshIndicator, Material 2). A drag let go flings
// as Flutter's default physics do on the platform (g_list_physics). The owner lays out its items,
// draws them and says what a point is on.
//
// Also the RefreshIndicator itself (Refresh_Indicator), for an app list that does its own gestures.

import "core:math"
import "core:time"

// What a point is on: the owner's kinds (0 = nothing) and indices.
List_Hit :: struct {
	kind:  int,
	item:  int,
	index: int,
}

// Points are content coordinates (view y + scroll) unless said otherwise.
Canvas_List :: struct {
	user:        rawptr,
	// Lays the items out for `width`; returns the content's height.
	layout:      proc(user: rawptr, p: ^Painter, width: f64) -> f64,
	// Draws the visible part (content y = view y + scroll); `press` is what the press is on.
	draw:        proc(user: rawptr, p: ^Painter, width, height, scroll: f64, press: List_Hit),
	hit:         proc(user: rawptr, x, y: f64) -> List_Hit,
	tap:         proc(user: rawptr, hit: List_Hit, x, y: f64),
	long:        proc(user: rawptr, hit: List_Hit) -> bool, // optional; true: it took the press
	// Optional; true when the press only closed something of the owner's (a dialog, a menu).
	barrier:     proc(user: rawptr, x, y: f64) -> bool,
	scrolled:    proc(user: rawptr), // optional; after the scroll position moved
	// Optional; a drag from (x, y) asks it first (`start`): true keeps the drag for the owner's own
	// scrolling, which then gets each move's dy.
	drag:        proc(user: rawptr, x, y, dy: f64, start: bool) -> bool,
	drag_end:    proc(user: rawptr, cancelled: bool), // optional; the owner's drag, or a long press, let go (cancelled: no drop)
	// Optional; the wheel over (x, y): true when the owner scrolled something of its own instead.
	wheel:       proc(user: rawptr, x, y, dy: f64) -> bool,
	// Optional; a sideways drag (`start`: from (x, y)) or wheel over a row of the owner's that
	// scrolls horizontally: true takes it, the drag then gets each move's dx.
	hdrag:       proc(user: rawptr, x, y, dx: f64, start: bool) -> bool,
	hdrag_end:   proc(user: rawptr, cancelled: bool), // optional; that sideways drag let go
	hwheel:      proc(user: rawptr, x, y, dx: f64) -> bool,
	// Optional; whether a pull at view y may start now, and where the indicator's list begins
	// (view y), then the refresh itself.
	can_refresh: proc(user: rawptr, y: f64) -> (top: f64, ok: bool),
	refresh:     proc(user: rawptr),
	background:  Color, // alpha 0 = the palette's background
	thumb:       Color, // alpha 0 = black (white when dark) at 45%
	refresh_color:      Color, // the indicator's arc; alpha 0 = the palette's accent
	refresh_background: Color, // its circle; alpha 0 = #FAFAFA
	gpu:         bool,  // Canvas.gpu
}

Canvas_List_Handle :: Handle(Canvas_List_State)

@(private) Canvas_List_State :: struct {
	slot:        Slot_Id,
	list:        Canvas_List,
	scope:       ^Scope,
	canvas:      ^Canvas_State,
	scroll:      f64,
	width:       f64,
	height:      f64,
	content:     f64,
	down:        bool,
	down_x:      f64,
	down_y:      f64,
	last_x:      f64,
	last_y:      f64,
	down_scroll: f64,
	down_at:     time.Tick, // clock_tick's (a test's fake clock): the long press
	press_at:    time.Tick, // the real clock's: canvas_list_press, which apps compare with time.tick_since
	press:       List_Hit, // what the press is on; nothing once it became a drag
	dragging:    bool,
	inner:       bool,     // the drag is the owner's (Canvas_List.drag)
	horiz:       bool,     // the drag is the owner's sideways one (hdrag)
	long:        bool,     // a long press fired: the release taps nothing
	swallow:     bool,     // the press closed something: its release taps nothing
	pull:        Refresh_Indicator,
	pull_top:    f64,      // where the pulled list begins
	pull_ok:     bool,     // the drag began where it can pull to refresh: no overscroll at the top
	samples:     [LIST_SAMPLES]List_Sample, // the drag's latest points, for the velocity it is let go at
	sample_n:    int,
	fling:       List_Fling,
	notify:      bool,     // the fling moved it: `scrolled` after the frame
	prev, next:  ^Canvas_List_State, // g_canvas_lists
}

// What a drag let go does: Flutter's ScrollPhysics for the platform.
List_Physics :: enum {
	None,     // stops where it is let go (desktop: a mouse drag)
	Clamping, // Android: ClampingScrollPhysics, a fling that stops at the ends
	Bouncing, // iOS: BouncingScrollPhysics, a fling with friction, overscroll and a spring back
}

// The physics of every Canvas_List; tests set it.
@(private) g_list_physics: List_Physics = ODIN_PLATFORM_SUBTARGET_IOS ? .Bouncing : ODIN_PLATFORM_SUBTARGET == .Android ? .Clamping : .None

@(private) List_Sample :: struct {
	at: time.Tick,
	y:  f64,
}

@(private) List_Fling :: struct {
	mode:     enum { None, Friction, Clamping, Spring },
	start:    time.Tick,
	x0, v0:   f64, // scroll and its velocity (points, points per second) at `start`
	duration: f64, // Clamping
	distance: f64, // Clamping
	edge:     f64, // Spring: where it comes to rest
	c1, c2:   f64, // Spring: offset from the edge = c1·e^(r1·t) + c2·e^(r2·t)
}

@(private) LIST_SAMPLES :: 20
@(private) LIST_MIN_FLING :: 50.0   // kMinFlingVelocity
@(private) LIST_MAX_FLING :: 8000.0 // kMaxFlingVelocity
@(private) LIST_FRICTION :: 0.135   // BouncingScrollSimulation's FrictionSimulation drag
// ScrollSpring: mass 0.5, stiffness 100, damping ratio 1.1, overdamped: its two roots.
@(private) LIST_SPRING_R1 :: -9.075551
@(private) LIST_SPRING_R2 :: -22.036088

// Every live list, for the long-press timer. Linked through the states, which live in their
// scopes' arenas; canvas_list_dispose unlinks.
@(private) g_canvas_lists: ^Canvas_List_State

@(private) LIST_LONG_PRESS_MS :: 500 // kLongPressTimeout
@(private) LIST_DRAG_SLOP :: 8.0

canvas_list_create :: proc(l: Canvas_List, loc := #caller_location) -> Canvas_List_Handle {
	h := handle_new(Canvas_List_State, loc)
	h.list = l
	h.canvas = state(canvas_create({
		on_draw    = canvas_list_draw,
		on_pointer = canvas_list_pointer,
		on_scroll  = canvas_list_wheel,
		user       = h,
		gpu        = l.gpu,
	}, loc))
	h.next = g_canvas_lists
	if g_canvas_lists != nil do g_canvas_lists.prev = h
	g_canvas_lists = h
	scope_on_dispose(canvas_list_dispose, h)
	return handle_of(h)
}

@(private)
canvas_list_dispose :: proc(data: rawptr) {
	h := (^Canvas_List_State)(data)
	if h.prev != nil do h.prev.next = h.next
	else do g_canvas_lists = h.next
	if h.next != nil do h.next.prev = h.prev
}

@(private)
canvas_list_view :: proc(handle: Canvas_List_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.canvas.root
}

canvas_list_redraw :: proc(handle: Canvas_List_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_list_redraw", loc)
	if !ok do return
	canvas_redraw(handle_of(h.canvas))
}

canvas_list_scroll :: proc(handle: Canvas_List_Handle, loc := #caller_location) -> f64 {
	h, ok := handle_get(handle, "canvas_list_scroll", loc)
	return ok ? h.scroll : 0
}

// Scrolls to `y`, clamped to the content as last laid out; `scrolled` hears of a move.
canvas_list_scroll_to :: proc(handle: Canvas_List_Handle, y: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_list_scroll_to", loc)
	if !ok do return
	list_scroll_to(h, y)
}

// The offset for the next layout, clamped there (a restored offset over new content); no `scrolled`.
canvas_list_set_scroll :: proc(handle: Canvas_List_Handle, y: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_list_set_scroll", loc)
	if !ok do return
	h.fling = {}
	h.scroll = y
	canvas_redraw(handle_of(h.canvas))
}

// The size at the last layout.
canvas_list_size :: proc(handle: Canvas_List_Handle, loc := #caller_location) -> (width, height: f64) {
	h, ok := handle_get(handle, "canvas_list_size", loc)
	if !ok do return
	return h.width, h.height
}

// Where and when the current or last press went down, in view coordinates (`at` tells presses apart).
canvas_list_press :: proc(handle: Canvas_List_Handle, loc := #caller_location) -> (x, y: f64, at: time.Tick) {
	h, ok := handle_get(handle, "canvas_list_press", loc)
	if !ok do return
	return h.down_x, h.down_y, h.press_at
}

// Applies from the next draw.
canvas_list_set_background :: proc(handle: Canvas_List_Handle, color: Color, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_list_set_background", loc)
	if !ok do return
	h.list.background = color
}

// A pointer as the canvas would deliver it (view coordinates), for scripted runs.
canvas_list_send :: proc(handle: Canvas_List_Handle, kind: Pointer, x, y: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_list_send", loc)
	if !ok do return
	canvas_pointer_notify(h.canvas, kind, x, y)
}

// The `user` of the list `p` draws (from its callbacks), nil for another canvas.
canvas_list_user :: proc(p: ^Painter) -> rawptr {
	if p == nil || p.h == nil || p.h.canvas.on_draw != canvas_list_draw do return nil
	return (^Canvas_List_State)(p.h.canvas.user).list.user
}

@(private)
list_scroll_to :: proc(h: ^Canvas_List_State, target: f64) {
	h.fling = {}
	y := math.round(clamp(target, 0, max(0, h.content - h.height)))
	if y == h.scroll do return
	h.scroll = y
	if h.list.scrolled != nil do h.list.scrolled(h.list.user)
	canvas_redraw(handle_of(h.canvas))
}

@(private)
canvas_list_wheel :: proc(user: rawptr, dx, dy: f64) {
	h := (^Canvas_List_State)(user)
	o := h.list
	src := h.canvas.scroll
	if o.hwheel != nil && abs(dx) > abs(dy) && src.has_position && o.hwheel(o.user, src.x, src.y + h.scroll, dx) do return
	if o.wheel != nil && src.has_position && o.wheel(o.user, src.x, src.y + h.scroll, dy) do return
	list_scroll_to(h, clamp(h.scroll, 0, max(0, h.content - h.height)) + dy)
}

@(private)
canvas_list_pointer :: proc(user: rawptr, kind: Pointer, x, y: f64) {
	h := (^Canvas_List_State)(user)
	o := h.list
	redraw := handle_of(h.canvas)
	if kind == .Down && o.barrier != nil && o.barrier(o.user, x, y + h.scroll) {
		h.swallow = true
		canvas_redraw(redraw)
		return
	}
	if h.swallow {
		if kind == .Up || kind == .Cancel do h.swallow = false
		return
	}
	switch kind {
	case .Down:
		caught := h.fling.mode != .None || list_out_of_range(h)
		h.fling = {}
		h.down, h.dragging, h.long = true, false, false
		h.down_y, h.down_scroll, h.down_at, h.press_at = y, h.scroll, clock_tick(), time.tick_now()
		h.down_x, h.last_y, h.inner, h.horiz, h.last_x = x, y, false, false, x
		h.sample_n = 0
		list_sample(h, y)
		// A press that stops a fling only stops it (a ScrollView's tap while it scrolls).
		h.press = caught ? {} : o.hit(o.user, x, y + h.scroll)
		if h.press.kind != 0 && o.long != nil do post_after_as(LIST_LONG_PRESS_MS, canvas_list_long_press, nil, "")
		canvas_redraw(redraw)
	case .Move:
		if !h.down do return
		list_sample(h, y)
		if !h.dragging && o.hdrag != nil && abs(x - h.down_x) > LIST_DRAG_SLOP && abs(x - h.down_x) > abs(y - h.down_y) && o.hdrag(o.user, h.down_x, h.down_y + h.scroll, 0, true) {
			h.dragging, h.horiz, h.press = true, true, {}
			canvas_redraw(redraw)
		}
		if !h.dragging && abs(y - h.down_y) > LIST_DRAG_SLOP {
			h.dragging = true
			h.inner = o.drag != nil && o.drag(o.user, h.down_x, h.down_y + h.scroll, 0, true)
			h.press = {}
			if h.down_scroll <= 0 && o.can_refresh != nil do _, h.pull_ok = o.can_refresh(o.user, h.down_y)
			else do h.pull_ok = false
			canvas_redraw(redraw)
		}
		if h.horiz {
			o.hdrag(o.user, x, y + h.scroll, x - h.last_x, false)
			canvas_redraw(redraw)
		} else if h.inner {
			o.drag(o.user, x, y + h.scroll, y - h.last_y, false)
			canvas_redraw(redraw)
		} else if h.dragging && g_list_physics == .Bouncing && !h.pull_ok {
			list_drag_bouncing(h, y - h.last_y)
		} else if h.dragging {
			target := h.down_scroll - (y - h.down_y)
			can := false
			// RefreshIndicatorTriggerMode.onEdge: only a drag that began at the top (or bouncing off it)
			if h.pull.state == .None && h.down_scroll <= 0 && o.can_refresh != nil do h.pull_top, can = o.can_refresh(o.user, h.down_y)
			if refresh_indicator_drag(&h.pull, target, h.height - h.pull_top, can) do canvas_redraw(redraw)
			list_scroll_to(h, target)
		}
		h.last_y, h.last_x = y, x
	case .Up, .Cancel:
		press := h.press
		inner, long, horiz, dragging := h.inner, h.long, h.horiz, h.dragging // the Up's point isn't a sample (as in Flutter)
		h.down, h.dragging, h.press, h.inner, h.horiz, h.long = false, false, {}, false, false, false
		canvas_redraw(redraw)
		if (inner || long) && o.drag_end != nil do o.drag_end(o.user, kind == .Cancel) // a long press may have lifted something
		if horiz && o.hdrag_end != nil do o.hdrag_end(o.user, kind == .Cancel)
		if kind == .Cancel do h.pull.armed = false // a cancelled pull slides back
		if pulled, refresh := refresh_indicator_release(&h.pull); pulled {
			if refresh && o.refresh != nil do o.refresh(o.user) // Flutter's comes after the 150 ms snap
			return
		}
		if dragging && !inner && !horiz {
			list_fling_start(h, kind == .Up ? -list_velocity(h) : 0)
			return
		}
		if g_list_physics == .Bouncing && list_out_of_range(h) do list_fling_start(h, 0) // a held bounce springs back
		if kind == .Cancel || long || press.kind == 0 do return
		if up := o.hit(o.user, x, y + h.scroll); up != press do return
		o.tap(o.user, press, x, y + h.scroll)
	}
}

@(private)
canvas_list_long_press :: proc(_: rawptr) {
	for h := g_canvas_lists; h != nil; h = h.next {
		if h.list.long == nil || !scope_live(h.scope) || !h.down || h.dragging || h.press.kind == 0 || h.long do continue
		if time.duration_milliseconds(time.tick_diff(h.down_at, clock_tick())) < LIST_LONG_PRESS_MS - 20 do continue
		took: bool
		{
			callback_in(h.slot, "long")
			took = h.list.long(h.list.user, h.press)
		}
		if took {
			h.long = true
			h.press = {}
			canvas_redraw(handle_of(h.canvas))
		}
	}
}

@(private)
canvas_list_draw :: proc(user: rawptr, p: ^Painter, width, height: f64) {
	h := (^Canvas_List_State)(user)
	o := h.list
	h.width, h.height = width, height
	fill_rect(p, 0, 0, width, height, o.background.a > 0 ? o.background : theme_palette().background)
	h.content = o.layout(o.user, p, width)
	moving := list_fling_step(h)
	if !moving && !(h.down && g_list_physics == .Bouncing) do h.scroll = math.round(clamp(h.scroll, 0, max(0, h.content - height)))
	o.draw(o.user, p, width, height, h.scroll, h.press)
	if moving do canvas_redraw(p.canvas)
	if h.pull.state != .None {
		clip_push(p, 0, h.pull_top, width, max(0, height - h.pull_top))
		if refresh_indicator_draw(&h.pull, p, width, h.pull_top, o.refresh_color, o.refresh_background) do canvas_redraw(p.canvas)
		clip_pop(p)
	}
	auto_region(p, .Scrollable, 0, 0, width, height, type = "Scrollable", scroll = {vertical = true, before = max(0, h.scroll), after = max(0, h.content - height - h.scroll)})
	if h.content > height {
		thumb := o.thumb
		if thumb.a == 0 do thumb = theme_dark() ? {1, 1, 1, 0.45} : {0, 0, 0, 0.45}
		bar_h := max(48, height * height / h.content)
		bar_y := (height - bar_h) * clamp(h.scroll / (h.content - height), 0, 1)
		list_pill(p, width - 10, bar_y + 2, 8, bar_h - 4, thumb)
	}
}

// A vertical bar with half-circle ends.
@(private)
list_pill :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	r := w / 2
	if h <= w {
		fill_ellipse(p, x, y, w, h, color)
		return
	}
	// Each cap only outside the rect: a translucent overlap would draw darker.
	fill_rect(p, x, y + r, w, h - 2 * r, color)
	clip_push(p, x, y, w, r)
	fill_ellipse(p, x, y, w, w, color)
	clip_pop(p)
	clip_push(p, x, y + h - r, w, r)
	fill_ellipse(p, x, y + h - w, w, w, color)
	clip_pop(p)
}

// Flutter's RefreshIndicator (Material 2) over a list. `pos` is its position controller: the drag
// past the top over a quarter of the list's height, up to 1. From 2/3 on (its colour opaque) it is
// armed and stays there; a release at 1 refreshes, snapping to 2/3 and shrinking away, and an
// earlier one slides it back up. Canvas_List runs one; a list with its own gestures calls the
// refresh_indicator_* procs from them and its draw.
Refresh_Indicator :: struct {
	state: enum { None, Drag, Cancel, Snap, Done },
	pos:   f64,
	armed: bool,
	from:  f64,       // where the animation started
	start: time.Tick, // when
}

@(private) PULL_EXTENT       :: 0.25 // _kDragContainerExtentPercentage
@(private) PULL_LIMIT        :: 1.5  // _kDragSizeFactorLimit
@(private) PULL_DISPLACEMENT :: 40.0
@(private) PULL_SIZE         :: 41.0 // RefreshProgressIndicator: the circle, its margin 4, padding 12 and stroke
@(private) PULL_MARGIN       :: 4.0
@(private) PULL_PADDING      :: 12.0
@(private) PULL_STROKE       :: 2.5
@(private) PULL_SNAP_S       :: 0.15
@(private) PULL_SCALE_S      :: 0.2
@(private) PULL_BOX          :: 48.0 // a Scroll's indicator canvas: the circle and its shadow
@(private) PULL_SLOP         :: 8.0  // points a Scroll's touch drag goes down before it pulls (GTK, Windows)
@(private) PULL_FRAME_MS     :: 16   // a Scroll's indicator settling, a frame
@(private) PULL_BACKGROUND   :: Color{0.98, 0.98, 0.98, 1}

// A drag's scroll target past the top (target < 0) for a list `height` high, when it `can`
// refresh: true while the indicator follows the drag.
refresh_indicator_drag :: proc(r: ^Refresh_Indicator, target, height: f64, can: bool) -> bool {
	if r.state != .Drag && !(target < 0 && r.state == .None && can) do return false
	r.state = .Drag
	pos := max(0, -target) / (height * PULL_EXTENT)
	if r.armed do pos = max(pos, 1 / PULL_LIMIT)
	r.pos = clamp(pos, 0, 1)
	if r.pos >= 1 / PULL_LIMIT do r.armed = true
	return true
}

// The drag let go: `pulled` when it was the indicator's, `refresh` when it reached the end.
refresh_indicator_release :: proc(r: ^Refresh_Indicator) -> (pulled, refresh: bool) {
	if r.state != .Drag do return false, false
	refresh = r.armed && r.pos >= 1
	r^ = {state = refresh ? .Snap : .Cancel, pos = r.pos, from = r.pos, start = clock_tick()}
	return true, refresh
}

// The indicator at its position (animating after a release), sliding down from above the list's
// top `top` as SizeTransition brings it: the circle's top is 89 f - 45 for size factor f = 1.5 pos.
// `color` (alpha 0: the accent) is the arc's, `background` (alpha 0: #FAFAFA) the circle's. True
// while it animates: the caller redraws.
refresh_indicator_draw :: proc(r: ^Refresh_Indicator, p: ^Painter, width, top: f64, color, background: Color) -> (animating: bool) {
	pos, scale, shown := refresh_indicator_step(r)
	if !shown do return false
	y := top + refresh_indicator_top(pos)
	arc := color.a > 0 ? color : theme_palette().accent
	circle := background.a > 0 ? background : PULL_BACKGROUND
	refresh_progress_draw(p, width / 2, y + PULL_SIZE / 2, pos * 0.75, min(1, pos * PULL_LIMIT), scale, arc, circle)
	return r.state != .Drag
}

// The indicator's position and scale now, its animation advanced by the clock; not `shown` when
// it is idle (it may become idle by this step and still show this frame).
@(private)
refresh_indicator_step :: proc(r: ^Refresh_Indicator) -> (pos, scale: f64, shown: bool) {
	pos, scale = r.pos, 1.0
	t := time.duration_seconds(time.tick_diff(r.start, clock_tick()))
	switch r.state {
	case .None:
		return 0, 0, false
	case .Drag:
	case .Cancel:
		k := min(1, t / PULL_SCALE_S)
		pos = r.from * (1 - k)
		if k >= 1 do r.state = .None
	case .Snap:
		k := min(1, t / PULL_SNAP_S)
		pos = r.from + (1 / PULL_LIMIT - r.from) * k
		if k >= 1 do r.state, r.start = .Done, clock_tick()
	case .Done:
		pos = 1 / PULL_LIMIT
		scale = 1 - min(1, t / PULL_SCALE_S)
		if scale <= 0 do r.state = .None
	}
	return pos, scale, true
}

// The circle's top below the list's for `pos`.
@(private)
refresh_indicator_top :: proc "contextless" (pos: f64) -> f64 {
	return (PULL_DISPLACEMENT + PULL_SIZE + 2 * PULL_MARGIN) * pos * PULL_LIMIT - PULL_SIZE - PULL_MARGIN
}

// RefreshProgressIndicator for `value` (0 to 0.75): a light circle (elevation 2) holding the
// arrow, an arc that the frozen indeterminate animation lengthens and turns as the value grows
// (_RefreshProgressIndicatorState), drawn at `alpha` and scaled around its centre.
@(private)
refresh_progress_draw :: proc(p: ^Painter, cx, cy, value, alpha, scale: f64, arc, circle: Color) {
	if scale <= 0 do return
	r := PULL_SIZE / 2 * scale
	fill_ellipse(p, cx - r - 0.5, cy - r + 0.5, 2 * r + 1, 2 * r + 2, {0, 0, 0, 0x14 / 255.0})
	fill_ellipse(p, cx - r, cy - r + 0.75, 2 * r, 2 * r + 0.5, {0, 0, 0, 0x24 / 255.0})
	fill_ellipse(p, cx - r, cy - r, 2 * r, 2 * r, circle)

	i := clamp((value - 0.1) / 0.23, 0, 1) // Interval(0.1, 0.33): the head and the arrowhead
	turn := value < 0.33 ? -0.1 - 0.1 * value / 0.33 : -0.2 + 1.55 * (value - 0.33) / 0.67 // × π
	start := -90 + 153 * i + 180 * turn // degrees
	sweep := max(1.05 * fast_out_slow_in(i) * 270, 0.1)
	color := arc
	color.a = f32(alpha)
	radius := (PULL_SIZE / 2 - PULL_PADDING) * scale
	stroke := PULL_STROKE * scale
	stroke_arc(p, cx, cy, radius, start, sweep, color, stroke)
	if i <= 0 do return
	// The arrowhead: a triangle across the arc's end, its point ahead (clockwise).
	end := (start + sweep) * math.PI / 180
	ux, uy := math.cos(end), math.sin(end)
	a := 2 * stroke * i
	bx0, by0 := cx + ux * (radius - a), cy + uy * (radius - a)
	bx1, by1 := cx + ux * (radius + a), cy + uy * (radius + a)
	tx, ty := cx + ux * radius - uy * a, cy + uy * radius + ux * a
	tri := [3][2]f64{{tx, ty}, {bx0, by0}, {bx1, by1}}
	fill_polygon(p, tri[:], color)
}

// ---- fling ----

@(private)
list_sample :: proc(h: ^Canvas_List_State, y: f64) {
	if h.sample_n == LIST_SAMPLES {
		copy(h.samples[:], h.samples[1:])
		h.sample_n -= 1
	}
	h.samples[h.sample_n] = {clock_tick(), y}
	h.sample_n += 1
}

// The finger's velocity (points per second, down positive) when it let go: a least-squares line
// through the last 100 ms of points, none after a 40 ms pause (VelocityTracker's horizon and
// assumePointerMoveStoppedMilliseconds).
@(private)
list_velocity :: proc(h: ^Canvas_List_State) -> f64 {
	if h.sample_n < 2 do return 0
	last := h.samples[h.sample_n - 1]
	if time.duration_milliseconds(time.tick_diff(last.at, clock_tick())) > 40 do return 0 // it stopped before letting go
	first := h.sample_n - 1
	for i := h.sample_n - 2; i >= 0; i -= 1 {
		gap := time.duration_milliseconds(time.tick_diff(h.samples[i].at, h.samples[i + 1].at))
		age := time.duration_milliseconds(time.tick_diff(h.samples[i].at, last.at))
		if gap > 40 || age > 100 do break
		first = i
	}
	n := f64(h.sample_n - first)
	if n < 2 do return 0
	st, sy, stt, sty: f64
	for i in first ..< h.sample_n {
		t := time.duration_seconds(time.tick_diff(last.at, h.samples[i].at)) // ≤ 0
		st += t
		sy += h.samples[i].y
		stt += t * t
		sty += t * h.samples[i].y
	}
	den := n * stt - st * st
	if den <= 0 do return 0
	return clamp((n * sty - st * sy) / den, -LIST_MAX_FLING, LIST_MAX_FLING)
}

@(private)
list_max_scroll :: proc(h: ^Canvas_List_State) -> f64 {
	return max(0, h.content - h.height)
}

@(private)
list_out_of_range :: proc(h: ^Canvas_List_State) -> bool {
	return h.scroll < 0 || h.scroll > list_max_scroll(h)
}

// A drag's move past an end under BouncingScrollPhysics: harder the further out it is
// (applyPhysicsToUserOffset); `dy` is the finger's, down positive.
@(private)
list_drag_bouncing :: proc(h: ^Canvas_List_State, dy: f64) {
	top, bottom := 0.0, list_max_scroll(h)
	offset := dy
	if list_out_of_range(h) {
		past_start := max(top - h.scroll, 0)
		past_end := max(h.scroll - bottom, 0)
		past := max(past_start, past_end)
		easing := (past_start > 0 && offset < 0) || (past_end > 0 && offset > 0)
		f := easing ? list_friction((past - abs(offset)) / h.height) : list_friction(past / h.height)
		// _applyFriction
		total, rest := 0.0, abs(offset)
		limit := past / f
		if rest < limit do total = rest * f
		else do total = past + (rest - limit)
		offset = math.sign(offset) * total
	}
	list_set_scroll(h, h.scroll - offset)
}

// BouncingScrollPhysics.frictionFactor.
@(private)
list_friction :: proc(overscroll_fraction: f64) -> f64 {
	o := clamp(overscroll_fraction, 0, 1)
	return 0.52 * (1 - o) * (1 - o)
}

// The scroll as it moves under a drag or a fling: outside the ends while it bounces; `scrolled`
// hears of it after the frame.
@(private)
list_set_scroll :: proc(h: ^Canvas_List_State, target: f64) {
	y := math.round(target)
	if y == h.scroll do return
	h.scroll = y
	canvas_redraw(handle_of(h.canvas))
	if h.list.scrolled == nil || h.notify do return
	h.notify = true
	post_after(0, list_notify_scrolled, nil)
}

@(private)
list_notify_scrolled :: proc(_: rawptr) {
	for h := g_canvas_lists; h != nil; h = h.next {
		if !h.notify do continue
		h.notify = false
		if h.list.scrolled != nil && scope_live(h.scope) do h.list.scrolled(h.list.user)
	}
}

// After a drag let go at scroll velocity `v`: a fling, a spring back from past an end, or nothing.
@(private)
list_fling_start :: proc(h: ^Canvas_List_State, v: f64) {
	h.fling = {}
	top, bottom := 0.0, list_max_scroll(h)
	now := clock_tick()
	switch g_list_physics {
	case .None:
		return
	case .Bouncing:
		if h.scroll < top || h.scroll > bottom {
			list_spring_start(h, h.scroll < top ? top : bottom, h.scroll, v, now)
		} else if abs(v) >= LIST_MIN_FLING {
			h.fling = {mode = .Friction, start = now, x0 = h.scroll, v0 = v}
		}
	case .Clamping:
		if abs(v) < LIST_MIN_FLING || (v < 0 && h.scroll <= top) || (v > 0 && h.scroll >= bottom) do return
		// ClampingScrollSimulation: Android's OverScroller spline.
		RATE :: 2.358201815 // ln(0.78) / ln(0.9)
		INFLEXION :: 0.35
		PHYSICAL :: 0.84 * 9.80665 * 39.37 * 160.0
		reference := 0.015 * PHYSICAL / INFLEXION
		duration := RATE * INFLEXION * math.pow(abs(v) / reference, 1 / (RATE - 1))
		h.fling = {mode = .Clamping, start = now, x0 = h.scroll, v0 = v, duration = duration, distance = v * duration / RATE}
	}
	canvas_redraw(handle_of(h.canvas))
}

// ScrollSpring from scroll `x` past `edge`, at velocity `v`, to rest at the edge.
@(private)
list_spring_start :: proc(h: ^Canvas_List_State, edge, x, v: f64, at: time.Tick) {
	x0 := x - edge
	c1 := (v - x0 * LIST_SPRING_R2) / (LIST_SPRING_R1 - LIST_SPRING_R2)
	h.fling = {mode = .Spring, start = at, edge = edge, c1 = c1, c2 = x0 - c1}
}

// Moves the scroll to where the fling is now; false once it has stopped (or there is none).
@(private)
list_fling_step :: proc(h: ^Canvas_List_State) -> bool {
	f := &h.fling
	now := clock_tick()
	t := time.duration_seconds(time.tick_diff(f.start, now))
	top, bottom := 0.0, list_max_scroll(h)
	switch f.mode {
	case .None:
		return false
	case .Friction:
		k := math.pow(LIST_FRICTION, t)
		v := f.v0 * k
		x := f.x0 + f.v0 * (k - 1) / math.ln(LIST_FRICTION)
		if x < top || x > bottom {
			list_spring_start(h, x < top ? top : bottom, x, v, now)
			list_set_scroll(h, x)
			return true
		}
		list_set_scroll(h, x)
		if abs(v) < 10 do h.fling = {}
	case .Clamping:
		x := f.x0 + f.distance
		if t < f.duration do x = f.x0 + f.distance * (1 - math.pow(1 - t / f.duration, 2.358201815))
		else do h.fling = {}
		if x <= top || x >= bottom {
			x = clamp(x, top, bottom)
			h.fling = {}
		}
		list_set_scroll(h, x)
	case .Spring:
		e1, e2 := math.exp(LIST_SPRING_R1 * t), math.exp(LIST_SPRING_R2 * t)
		off := f.c1 * e1 + f.c2 * e2
		v := f.c1 * LIST_SPRING_R1 * e1 + f.c2 * LIST_SPRING_R2 * e2
		if abs(off) < 0.5 && abs(v) < 20 {
			edge := f.edge
			h.fling = {}
			list_set_scroll(h, edge)
			return false
		}
		list_set_scroll(h, f.edge + off)
	}
	return h.fling.mode != .None
}
