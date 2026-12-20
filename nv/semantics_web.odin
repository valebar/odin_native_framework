#+build js
#+private
package nv

// The semantics mirror, on with nv.start({semantics: true}): what each canvas draw records for
// automation (automation.odin) is kept by nv.js as invisible elements over the canvas (semSync),
// for screen readers, find in page and the keyboard. Only a draw whose record changed crosses,
// and not while a list in the canvas scrolls.

import "core:hash"
import "core:mem"
import "core:time"

SEM_STRIDE :: 21 // f64s per item, as semSync reads them
SEM_SETTLE_MS :: 150 // how long a scroll stands still before the mirror follows

// After a draw. A draw that moved a `.Scrollable` (a Canvas_List scrolling, flinging or snapping
// back) waits: the mirror follows once the offsets stood still SEM_SETTLE_MS (semantics_settle).
semantics_sync :: proc(h: ^Canvas_State) {
	c := h.auto
	if c == nil do return
	x := hash.fnv64a(nil)
	for &it in c.items do if it.kind == .Scrollable do x = hash.fnv64a(mem.ptr_to_bytes(&it.scroll.before), x)
	moved := x != c.scrolled && c.mirrored != 0 // the first draw shows at once
	c.scrolled = x
	if moved {
		if c.moved == {} {
			k := new(Canvas_Handle, nv_heap())
			k^ = handle_of(h)
			post_after_as(SEM_SETTLE_MS, semantics_settle, k, "")
		}
		c.moved = clock_tick()
		return
	}
	if c.moved == {} do semantics_send(h) // else the settle timer redraws
}

// The settle timer: once the scroll stood still SEM_SETTLE_MS, a redraw records the canvas in full
// (auto_text skips text meanwhile) and sends it; else again later. Nothing once the canvas is gone.
semantics_settle :: proc(user: rawptr) {
	k := (^Canvas_Handle)(user)
	h := state(k^)
	if h == nil || h.auto == nil || !scope_live(h.scope) {
		free(k, nv_heap())
		return
	}
	if left := SEM_SETTLE_MS - int(time.duration_milliseconds(time.tick_diff(h.auto.moved, clock_tick()))); left > 0 {
		post_after_as(left, semantics_settle, k, "")
		return
	}
	h.auto.moved = {}
	canvas_redraw(k^)
	free(k, nv_heap())
}

// Sends the canvas's record to nv.js unless it is what the mirror already shows. What a later
// `.Barrier` covers is left out, as automation_snapshot leaves it out of hits.
semantics_send :: proc(h: ^Canvas_State) {
	c := h.auto
	buf, bars := &g_web.sem, &g_web.sem_bars
	if buf.allocator.procedure == nil do buf.allocator, bars.allocator = nv_heap(), nv_heap()
	clear(buf)
	clear(bars)
	for it, i in c.items do if it.kind == .Barrier do append(bars, i)
	items: for it, i in c.items {
		if it.kind != .Text && it.kind != .Region && it.kind != .Control do continue
		cx, cy := it.rect[0] + it.rect[2] / 2, it.rect[1] + it.rect[3] / 2
		for b in bars do if b > i && auto_inside(cx, cy, c.items[b].rect) do continue items
		weight, italic, font := web_text_font(it.style)
		w := it.whole // placed whole (the canvas's edge cuts it), tapped at the centre of what shows
		append(buf,
			f64(it.kind), w[0], w[1], w[2], w[3], cx, cy,
			f64(it.strs[0][0]), f64(it.strs[0][1]), // type
			f64(it.strs[2][0]), f64(it.strs[2][1]), // tooltip
			f64(it.strs[3][0]), f64(it.strs[3][1]), // text
			f64(it.strs[4][0]), f64(it.strs[4][1]), // link
			it.style.size, f64(weight), f64(italic ? 1 : 0), f64(font), it.style.letter_spacing, f64(it.value),
		)
	}
	x := hash.fnv64a(c.text[:], hash.fnv64a(mem.slice_to_bytes(buf[:])))
	if x == c.mirrored do return
	c.mirrored = x
	js_sem_sync(Web_Id(uintptr(h.view)), raw_data(buf[:]), i32(len(buf) / SEM_STRIDE), raw_data(c.text[:]))
}
