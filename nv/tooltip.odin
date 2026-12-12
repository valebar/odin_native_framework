#+private
package nv

// Tooltips, after Flutter's Tooltip: the canvas areas auto_region gives a tooltip, recorded by every
// draw (automation or not), shown on hover by the desktops' native tooltips (canvas_hover_notify →
// the backend's canvas_tooltip; GTK asks itself through query-tooltip) and, on touch, after a
// 500 ms press as Material 2's bubble (tip_bubble_show), which ends the press with Pointer.Cancel.

import "base:runtime"
import "core:math"

TIP_LONG_PRESS_MS :: 500
TIP_SLOP          :: 10   // points a long press may move
TIP_HIDE_MS       :: 1500 // the bubble stays this long after the finger lifts
// Material 2's mobile bubble.
TIP_PAD_H         :: 16
TIP_PAD_V         :: 4
TIP_MIN_HEIGHT    :: 32
TIP_RADIUS        :: 4
TIP_FONT_SIZE     :: 14
TIP_OFFSET        :: 24 // below (or above) the area's centre
TIP_MARGIN        :: 10 // from the window's edges

// A press is a touch's (long-press tooltips) on the phones; mice hover instead.
TOUCH_POINTER :: ODIN_PLATFORM_SUBTARGET_IOS || ODIN_PLATFORM_SUBTARGET == .Android

// What a canvas's last draw recorded: the tooltip and cursor areas and the barriers, in draw order.
Tip_Canvas :: struct {
	items:  [dynamic]Tip_Item,
	text:   [dynamic]u8,
	hash:   u64, // of the items and texts, at the draw's end
	synced: u64, // the hash a backend that installs every area last installed (tip_items_changed)
}

Tip_Item :: struct {
	rect:    [4]f64, // canvas points, after the transforms, inside the clip
	text:    [2]i32, // offset and length in Tip_Canvas.text; 0 long: no tooltip
	cursor:  Cursor,
	barrier: bool,
	_:       [6]u8,  // no padding: tip_draw_end hashes the bytes
}

// The transform and clip of each pushed level while a canvas draws (canvas_draw_notify), for the
// rects automation and the tooltips record; h is nil outside a draw.
g_frames: struct {
	h: ^Canvas_State,
	f: [65]Auto_Frame,
}

g_tip: struct {
	// Hover (one mouse): the canvas under it, where, and the area its native tooltip is armed for.
	hover:        ^Canvas_State,
	hx, hy:       f64,
	shown:        bool,
	rect:         [4]f64,
	text:         [dynamic]u8,
	blocked:      bool, // pressed or scrolled in `rect`: nothing until the pointer leaves it
	// Long press (touch).
	press:        ^Canvas_State,
	px, py:       f64,
	press_gen:    uintptr,
	// The bubble: its canvas (or the native view whose own tooltip it shows), and whether its
	// press still holds it.
	bubble:       ^Canvas_State,
	bubble_view:  View,
	bubble_held:  bool,
	bubble_gen:   uintptr,
}

// canvas_draw_notify's start: the frames, and the canvas's tooltip list emptied.
tip_draw_begin :: proc(h: ^Canvas_State, width, height: f64) -> (tracking: bool) {
	if t := h.tips; t != nil {
		clear(&t.items)
		clear(&t.text)
	}
	if g_frames.h != nil do return false // a nested draw: the outer one's frames stay
	g_frames.h = h
	g_frames.f[0] = {m = {1, 0, 0, 1, 0, 0}, clip = {0, 0, width, height}}
	return true
}

// canvas_draw_notify's end: a hovered area may have moved or gone.
tip_draw_end :: proc(h: ^Canvas_State, tracking: bool) {
	if tracking do g_frames.h = nil
	if t := h.tips; t != nil {
		// The tooltip areas and barriers with their indices (macOS's user data): a cursor-only area's move changes nothing.
		x := u64(14695981039346656037)
		for it, i in t.items {
			if it.text[1] == 0 && !it.barrier do continue
			k := struct{ i: int, it: Tip_Item }{i, it}
			k.it.cursor = .Default
			bytes := transmute([]u8)runtime.Raw_Slice{&k, size_of(k)}
			for b in bytes do x = (x ~ u64(b)) * 1099511628211
		}
		for b in t.text do x = (x ~ u64(b)) * 1099511628211
		t.hash = x
	}
	if g_tip.hover == h do tip_hover_update()
	if g_cursor.h == h do cursor_update()
}

// For a backend that installs every area as a native tooltip (macOS): whether the areas changed
// since it last asked.
tip_items_changed :: proc(h: ^Canvas_State) -> bool {
	t := h.tips
	if t == nil || t.hash == t.synced do return false
	t.synced = t.hash
	return true
}

// Item i's text, "" for a barrier or a stale index.
tip_item_text :: proc(h: ^Canvas_State, i: int) -> string {
	t := h.tips
	if t == nil || i < 0 || i >= len(t.items) do return ""
	s := t.items[i].text
	return string(t.text[s[0]:s[0] + s[1]])
}

// auto_region's record: an area with a tooltip and / or a cursor, or a barrier over the ones before it.
tip_record :: proc(p: ^Painter, r: [4]f64, text: string, cursor: Cursor, barrier: bool) {
	h := p.h
	if h == nil || h != g_frames.h do return // an offscreen draw records nothing
	if barrier && (h.tips == nil || len(h.tips.items) == 0) do return
	f := g_frames.f[p.clips]
	box := auto_intersect(auto_bounds(f.m, r), f.clip)
	if box[2] <= 0 || box[3] <= 0 do return
	if h.tips == nil {
		h.tips = new(Tip_Canvas, nv_heap())
		h.tips.items.allocator = nv_heap()
		h.tips.text.allocator = nv_heap()
	}
	t := h.tips
	it := Tip_Item{rect = box, cursor = cursor, barrier = barrier}
	if !barrier {
		it.text = {i32(len(t.text)), i32(len(text))}
		append(&t.text, text)
	}
	append(&t.items, it)
}

// The topmost area with a tooltip at (x, y), in canvas points; none under a barrier.
tip_at :: proc(h: ^Canvas_State, x, y: f64) -> (text: string, rect: [4]f64, ok: bool) {
	t := h.tips
	if t == nil do return
	#reverse for it in t.items {
		if !auto_inside(x, y, it.rect) do continue
		if it.barrier do return
		if it.text[1] == 0 do continue // a cursor's only
		return string(t.text[it.text[0]:it.text[0] + it.text[1]]), it.rect, true
	}
	return
}

// The canvas's scope disposer (canvas_create): nothing may point at it any more.
tip_canvas_dispose :: proc(data: rawptr) {
	h := (^Canvas_State)(data)
	if g_tip.hover == h do g_tip.hover, g_tip.shown, g_tip.blocked = nil, false, false
	if g_cursor.h == h do g_cursor.h, g_cursor.now = nil, .Default
	if g_tip.press == h do g_tip.press = nil
	if g_tip.bubble == h do tip_bubble_hide()
	if t := h.tips; t != nil {
		delete(t.items)
		delete(t.text)
		free(t, nv_heap())
		h.tips = nil
	}
}

// ---- hover (desktops) ----

// Called by the desktop backends for a mouse moving over the canvas with no button down, and with
// `inside` false when it left.
canvas_hover_notify :: proc(h: ^Canvas_State, x, y: f64, inside := true) {
	callback_enter() // the backend's tooltip allocates (wstr)
	defer callback_exit()
	if !inside || !scope_live(h.scope) {
		if g_tip.hover == h {
			tip_hover_hide()
			g_tip.hover, g_tip.blocked = nil, false
		}
		return
	}
	if g_tip.hover != h {
		tip_hover_hide()
		g_tip.hover, g_tip.blocked = h, false
	}
	g_tip.hx, g_tip.hy = x, y
	tip_hover_update()
}

// Arms the native tooltip for the area under the hover point, or takes it away.
tip_hover_update :: proc() {
	h := g_tip.hover
	if h == nil do return
	text, rect, ok := tip_at(h, g_tip.hx, g_tip.hy)
	if g_tip.blocked {
		if ok && rect == g_tip.rect do return
		g_tip.blocked = false
	}
	if !ok {
		tip_hover_hide()
		return
	}
	if g_tip.shown && rect == g_tip.rect && text == string(g_tip.text[:]) do return
	if g_tip.text.allocator.procedure == nil do g_tip.text.allocator = nv_heap()
	clear(&g_tip.text)
	append(&g_tip.text, text)
	g_tip.shown, g_tip.rect = true, rect
	g_backend.canvas_tooltip(h, text, rect)
}

tip_hover_hide :: proc() {
	if !g_tip.shown do return
	g_tip.shown = false
	if g_tip.hover != nil do g_backend.canvas_tooltip(g_tip.hover, "", {})
}

// A press or a scroll on h: its tooltip goes and stays away while the pointer is in that area.
tip_hover_block :: proc(h: ^Canvas_State) {
	if g_tip.hover != h || !g_tip.shown do return
	tip_hover_hide()
	g_tip.blocked = true
}

// The text the hovered canvas's native tooltip shows now ("" for none).
tip_hover_text :: proc(h: ^Canvas_State) -> string {
	return g_tip.hover == h && g_tip.shown ? string(g_tip.text[:]) : ""
}

// A view was hidden: the hover tooltip goes (it may have been over it); the next move brings it back.
tip_hover_reset :: proc() {
	tip_hover_hide()
	g_tip.hover, g_tip.blocked = nil, false
}

// A page or dialog came or went: no tooltip outlives what it was over.
tip_hide_all :: proc() {
	tip_hover_reset()
	cursor_leave()
	g_tip.press = nil
	tip_bubble_hide()
}

// ---- long press (touch) ----

// canvas_pointer_notify's part, before on_pointer: a press hides the tooltips and, by touch on an
// area with one, starts a long press; its end lets a shown bubble go TIP_HIDE_MS later.
tip_pointer :: proc(h: ^Canvas_State, kind: Pointer, x, y: f64, touch: bool) {
	switch kind {
	case .Down:
		tip_hover_block(h)
		tip_bubble_hide()
		g_tip.press = nil
		if !touch do return
		if _, _, ok := tip_at(h, x, y); !ok do return
		g_tip.press, g_tip.px, g_tip.py = h, x, y
		g_tip.press_gen += 1
		post_after_as(TIP_LONG_PRESS_MS, tip_long_press, rawptr(g_tip.press_gen), "")
	case .Move:
		if g_tip.press == h && math.hypot(x - g_tip.px, y - g_tip.py) > TIP_SLOP do g_tip.press = nil
	case .Up, .Cancel:
		if g_tip.press == h do g_tip.press = nil
		if g_tip.bubble == h && g_tip.bubble_held {
			g_tip.bubble_held = false
			post_after_as(TIP_HIDE_MS, tip_bubble_expire, rawptr(g_tip.bubble_gen), "")
		}
	}
}

// The press held still for TIP_LONG_PRESS_MS: the press ends with Cancel and the bubble shows.
tip_long_press :: proc(data: rawptr) {
	h := g_tip.press
	if uintptr(data) != g_tip.press_gen || h == nil do return
	g_tip.press = nil
	if !scope_live(h.scope) || h.scaling do return
	text, rect, ok := tip_at(h, g_tip.px, g_tip.py)
	if !ok do return
	if !h.cancelled {
		h.cancelled = true
		canvas_pointer_deliver(h, .Cancel, g_tip.px, g_tip.py, {})
		if !scope_live(h.scope) do return // on_pointer popped its page
	}
	tip_bubble_hide()
	g_tip.bubble, g_tip.bubble_held = h, true
	g_tip.bubble_gen += 1
	g_backend.tip_bubble(h, text, rect)
}

// A native view's own tooltip held by touch (iOS's long press; Android's is the platform's): on
// `began` the backend shows the bubble after this; the press's end lets it go TIP_HIDE_MS later.
tip_view_press :: proc(v: View, began: bool) {
	if began {
		tip_bubble_hide()
		g_tip.press = nil
		g_tip.bubble_view, g_tip.bubble_held = v, true
		g_tip.bubble_gen += 1
		return
	}
	if g_tip.bubble_view == v && g_tip.bubble_held {
		g_tip.bubble_held = false
		post_after_as(TIP_HIDE_MS, tip_bubble_expire, rawptr(g_tip.bubble_gen), "")
	}
}

tip_bubble_expire :: proc(data: rawptr) {
	if uintptr(data) == g_tip.bubble_gen do tip_bubble_hide()
}

tip_bubble_hide :: proc() {
	if g_tip.bubble == nil && g_tip.bubble_view == nil do return
	g_tip.bubble, g_tip.bubble_view, g_tip.bubble_held = nil, nil, false
	g_tip.bubble_gen += 1
	g_backend.tip_bubble(nil, "", {})
}

// Where the bubble goes, in window points: Flutter's positionDependentBox for a `size` box around
// `target` (the area's centre) in a `win` window, below it unless only above fits.
tip_bubble_box :: proc "contextless" (target: [2]f64, size: [2]f64, win: [2]f64) -> [4]f64 {
	w, h := size[0], max(size[1], TIP_MIN_HEIGHT)
	fits_below := target.y + TIP_OFFSET + h <= win.y - TIP_MARGIN
	fits_above := target.y - TIP_OFFSET - h >= TIP_MARGIN
	below := fits_above == fits_below ? true : fits_below
	y := below ? min(target.y + TIP_OFFSET, win.y - TIP_MARGIN) : max(target.y - TIP_OFFSET - h, TIP_MARGIN)
	spare := win.x - w
	x := spare <= 2 * TIP_MARGIN ? spare / 2 : clamp(target.x - w / 2, TIP_MARGIN, spare - TIP_MARGIN)
	return {x, y, w, h}
}

// The bubble's size for a text of `text` points (its padding and minimum height added).
tip_bubble_size :: proc "contextless" (text: [2]f64) -> [2]f64 {
	return {text[0] + 2 * TIP_PAD_H, max(text[1] + 2 * TIP_PAD_V, TIP_MIN_HEIGHT)}
}

// The widest the text may be in a `win_width` window before it wraps.
tip_text_max_width :: proc "contextless" (win_width: f64) -> f64 {
	return max(win_width - 2 * TIP_MARGIN - 2 * TIP_PAD_H, 40)
}

// Material 2's colours: white at 0.9 with black text in the dark theme, grey 700 at 0.9 with white.
tip_bubble_colors :: proc() -> (fill, text: Color) {
	if theme_dark() do return {1, 1, 1, 0.9}, {0, 0, 0, 1}
	return {0x61 / 255.0, 0x61 / 255.0, 0x61 / 255.0, 0.9}, {1, 1, 1, 1}
}
