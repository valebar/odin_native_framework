package nv

// Flutter's ListView.builder with native rows: `build` makes row `index` from any views (Row,
// Column, Container, Label, Image, …), in a scope of its own, once it comes within LIST_CACHE
// points of the viewport; a row LIST_DROP points out of it is dropped (its scope and views go) and
// built again when it comes back. A row is as tall as its views at the list's width, measured once
// built and remembered; rows never built count `estimate`. When a row above the viewport turns out
// taller or shorter than counted (after a jump, or a new width), the offset moves by the
// difference, so what shows stays put. With `sticky`, the last header row above the top is pinned
// there (a second build of it) until the next header pushes it up. The rest is the Scroll's: pull
// to refresh and the sideways drag hooks, in content points.
View_List :: struct {
	count:     proc(user: rawptr) -> int,
	build:     proc(user: rawptr, index: int) -> View,
	sticky:    proc(user: rawptr, index: int) -> bool, // optional: section headers
	estimate:  f64, // a row's height until built; 0: the first built rows' average
	on_scroll: proc(user: rawptr), // optional: the offset moved (view_list_offset), or the rows' height in all once measured
	on_width:  proc(user: rawptr, width: f64), // optional: the list's width changed, before its rows are measured at it; may reload
	hdrag:     proc(user: rawptr, x, y, dx: f64, start: bool) -> bool, // optional, see Scroll
	hdrag_end: proc(user: rawptr, cancelled: bool),
	hwheel:    proc(user: rawptr, x, y, dx: f64) -> bool,
	barrier:   proc(user: rawptr, x, y: f64) -> bool,
	on_refresh:         proc(user: rawptr), // optional, see Scroll
	refresh_color:      Color,
	refresh_background: Color,
	background: Color, // behind the rows and below the last; alpha 0 = none
	user:       rawptr,
}

View_List_Handle :: Handle(View_List_State)

@(private) LIST_CACHE    :: 250.0 // points past each edge of the viewport whose rows are built
@(private) LIST_DROP     :: 750.0 // points past an edge beyond which a built row is dropped
@(private) LIST_ESTIMATE :: 48.0  // a row's height before any was measured

@(private) List_Row :: struct {
	index: int,
	view:  View,
	node:  ^Node,
	scope: ^Scope, // the row's own; part of the list's
	y:     f64,    // content points, as last laid out
}

@(private) View_List_State :: struct {
	slot:      Slot_Id,
	list:      View_List,
	scope:     ^Scope,
	root:      View,  // embedded by the app
	holder:    View,  // the rows' parent, the Scroll's child (backend)
	scroll:    ^Scroll_State,
	overlay:   ^Overlay_Handle, // with sticky: over the Scroll, holding `pin`
	pin:       View,            // the pinned header's holder
	pinned:    List_Row,        // index -1: none
	pin_top:   f64,             // where its row sits in `pin`: 0, less while the next header pushes it
	pin_h:     f64,
	pin_place: Overlay_Place,
	pin_shown: bool,
	count:     int,
	width:     f64,             // the heights are at this width
	vh:        f64,             // the viewport's height (scroll_place)
	heights:   [dynamic]f64,    // per row: as measured, -1 before
	headers:   [dynamic]bool,   // per row: sticky's answer
	rows:      [dynamic]List_Row, // the built rows, by index
	spare:     [dynamic]List_Row, // the next measure's rows, swapped with `rows`
	est:       f64,             // what a row never built counts; 0 until set
	total:     f64,
	tell:      ^Timer,          // on_scroll for a new total, after the layout
}

view_list_create :: proc(l: View_List, loc := #caller_location) -> View_List_Handle {
	assert(l.count != nil && l.build != nil, "nv.view_list_create: count and build", loc = loc)
	h := handle_new(View_List_State, loc)
	h.list = l
	h.scope = scope_current()
	h.pinned.index = -1
	h.heights.allocator, h.headers.allocator, h.rows.allocator, h.spare.allocator = nv_heap(), nv_heap(), nv_heap(), nv_heap()
	h.holder = g_backend.holder_create()
	node_new(h.holder, Node_List{h, false})
	s := scroll_create({child = h.holder, user = l.user, on_refresh = l.on_refresh, refresh_color = l.refresh_color,
		refresh_background = l.refresh_background, hdrag = l.hdrag, hdrag_end = l.hdrag_end, hwheel = l.hwheel, barrier = l.barrier}, loc)
	h.scroll = state(s)
	h.scroll.list = h
	h.root = scroll_view(s)
	if l.sticky != nil {
		h.pin = g_backend.holder_create()
		node_new(h.pin, Node_List{h, true})
		h.overlay = overlay_new(h.root)
		h.root = h.overlay.root
		h.pin_place = {h = .Fill, v = .Start}
		overlay_put(h.overlay, h.pin, h.pin_place, true)
		view_hide(h.pin, true)
	}
	if l.background.a > 0 do h.root = view(container_create({color = l.background, child = h.root}))
	scope_on_dispose(view_list_dispose, h) // first of the list's: the rows go before their holder
	view_list_count(h, 0)
	return handle_of(h)
}

@(private)
view_list_view :: proc(handle: View_List_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Asks `count` again and builds the rows from `keep` on anew (measured again, sticky asked again);
// the rows before stay as they are (an appended page: keep = the old count). The offset stays.
view_list_reload :: proc(handle: View_List_Handle, keep := 0, loc := #caller_location) {
	h, ok := handle_get(handle, "view_list_reload", loc)
	if !ok || !scope_live(h.scope) do return
	view_list_count(h, keep)
	g_layout_dirty = true
}

// How far the rows are scrolled, in points from the top of the first.
view_list_offset :: proc(handle: View_List_Handle, loc := #caller_location) -> f64 {
	h, ok := handle_get(handle, "view_list_offset", loc)
	if !ok do return 0
	return g_backend.scroll_offset(h.scroll)
}

// Scrolls to `y` points from the top of the first row, without animation, clamped.
view_list_scroll_to :: proc(handle: View_List_Handle, y: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "view_list_scroll_to", loc)
	if !ok do return
	scroll_to(handle_of(h.scroll), y, loc)
}

// The viewport's size and the rows' height in all (rows never built at their estimate).
view_list_size :: proc(handle: View_List_Handle, loc := #caller_location) -> (viewport: [2]f64, content: f64) {
	h, ok := handle_get(handle, "view_list_size", loc)
	if !ok do return
	return h.scroll.viewport, h.total
}

// Row `index`'s top and height in content points (a row never built: estimated); ok false past
// the last.
view_list_row_rect :: proc(handle: View_List_Handle, index: int, loc := #caller_location) -> (y, height: f64, ok: bool) {
	h, live := handle_get(handle, "view_list_row_rect", loc)
	if !live || index < 0 || index >= h.count do return
	est := view_list_estimate(h)
	for i in 0 ..< index do y += row_height(h, i, est)
	return y, row_height(h, index, est), true
}

// Whether row `index` is built now (its views live); a pinned header's second build doesn't count.
view_list_built :: proc(handle: View_List_Handle, index: int, loc := #caller_location) -> bool {
	h, ok := handle_get(handle, "view_list_built", loc)
	if !ok do return false
	for r in h.rows do if r.index == index do return true
	return false
}

// The row at content point `y`, -1 past the last.
view_list_row_at :: proc(handle: View_List_Handle, y: f64, loc := #caller_location) -> int {
	h, ok := handle_get(handle, "view_list_row_at", loc)
	if !ok || y < 0 do return -1
	i, _ := view_list_find(h, y, view_list_estimate(h))
	return i
}

// `count` again; the rows from `keep` on forgotten (dropped, unmeasured).
@(private = "file")
view_list_count :: proc(h: ^View_List_State, keep: int) {
	callback_in(h.slot, "count")
	n := max(h.list.count(h.list.user), 0)
	stay := clamp(keep, 0, min(n, h.count))
	kept := 0
	for r in h.rows {
		if r.index < stay {
			h.rows[kept] = r
			kept += 1
		} else {
			view_list_drop(r, h.holder)
		}
	}
	resize(&h.rows, kept)
	if h.pinned.index >= stay do view_list_unpin(h)
	h.count = n
	resize(&h.heights, n)
	resize(&h.headers, n)
	for i in stay ..< n {
		h.heights[i] = -1
		h.headers[i] = false
		if h.list.sticky != nil {
			callback_in(h.slot, "sticky")
			h.headers[i] = h.list.sticky(h.list.user, i)
		}
	}
}

@(private = "file")
view_list_estimate :: proc(h: ^View_List_State) -> f64 {
	if h.list.estimate > 0 do return h.list.estimate
	return h.est > 0 ? h.est : LIST_ESTIMATE
}

// Row `i`'s height: as measured, else `est`.
@(private = "file")
row_height :: #force_inline proc(h: ^View_List_State, i: int, est: f64) -> f64 {
	return h.heights[i] >= 0 ? h.heights[i] : est
}

// The first row reaching below content point `y`, and its top; -1 past the last.
@(private = "file")
view_list_find :: proc(h: ^View_List_State, y, est: f64) -> (index: int, top: f64) {
	for i in 0 ..< h.count {
		row_h := row_height(h, i, est)
		if top + row_h > y do return i, top
		top += row_h
	}
	return -1, top
}

// Builds row `index` in a new scope of its own (part of the list's, so a pop detaches it too).
@(private = "file")
view_list_build :: proc(h: ^View_List_State, index: int) -> List_Row {
	sc, _ := scope_child_begin(h.scope)
	callback_in(h.slot, "build")
	v := h.list.build(h.list.user, index)
	assert(v != nil, "nv.View_List.build returned no view")
	return {index = index, view = v, node = node_of(v), scope = sc} // in sc: a view nv didn't make gets its node there
}

// Takes a built row out of `holder`; its widgets call the app no more and are freed (their
// handles die) once its views are gone.
@(private = "file")
view_list_drop :: proc(r: List_Row, holder: View) {
	scope_child_detach(r.scope)
	g_backend.holder_remove(holder, r.view, r.scope) // retires it
}

@(private = "file")
view_list_unpin :: proc(h: ^View_List_State) {
	if h.pinned.index < 0 do return
	view_list_drop(h.pinned, h.pin)
	h.pinned = {index = -1}
}

@(private = "file")
view_list_dispose :: proc(data: rawptr) {
	h := (^View_List_State)(data)
	for r in h.rows do scope_destroy(r.scope) // their views go with the holder's
	if h.pinned.index >= 0 do scope_destroy(h.pinned.scope)
	if h.tell != nil do h.tell.cancelled = true
	delete(h.rows)
	delete(h.spare)
	delete(h.heights)
	delete(h.headers)
}

// The Scroll moved: the next layout builds and drops rows for the new offset, unless the rows built
// still cover it.
@(private)
view_list_scrolled :: proc(h: ^View_List_State) {
	if !view_list_covers(h, g_backend.scroll_offset(h.scroll)) do g_layout_dirty = true
	if h.list.on_scroll != nil {
		callback_in(h.slot, "on_scroll")
		h.list.on_scroll(h.list.user)
	}
}

// Whether a layout at offset `off` would build and drop no row: the rows built are one run that
// covers the cache band and reaches past the drop band on neither side. A sticky list's pin moves
// with every offset.
@(private = "file")
view_list_covers :: proc(h: ^View_List_State, off: f64) -> bool {
	if h.list.sticky != nil || h.scroll.pending || len(h.rows) == 0 do return false
	first, last := h.rows[0], h.rows[len(h.rows) - 1]
	if last.index - first.index + 1 != len(h.rows) do return false
	top, bottom := off - LIST_CACHE, off + h.vh + LIST_CACHE
	end := last.y + h.heights[last.index]
	return (first.index == 0 || first.y <= top) && (last.index == h.count - 1 || end >= bottom) &&
		first.y + h.heights[first.index] >= top - LIST_DROP && last.y <= bottom + LIST_DROP
}

// Node_List's height at `width`: the rows near the viewport built and measured, those far from it
// dropped, the offset kept on what shows, the pinned header updated; the rows' height in all.
@(private)
view_list_measure :: proc(h: ^View_List_State, width: f64) -> f64 {
	sh := h.scroll
	if width != h.width && h.list.on_width != nil {
		callback_in(h.slot, "on_width")
		h.list.on_width(h.list.user, width)
	}
	off := sh.pending || sh.viewport.y <= 0 ? sh.offset : g_backend.scroll_offset(sh)
	// The anchor: the first row reaching below the top and how far the top is into it, as laid
	// out so far; it stays where it is.
	est := view_list_estimate(h)
	anchor, anchor_top := view_list_find(h, off, est)
	into := off - anchor_top
	remeasure := width != h.width // each row's old height still places it below, then it is forgotten
	h.width = width
	top, bottom := off - LIST_CACHE, off + h.vh + LIST_CACHE
	measured, measured_sum := 0, 0.0
	old_y, y := 0.0, 0.0
	anchor_old, anchor_y := 0.0, 0.0
	kept := &h.spare
	clear(kept)
	j := 0
	for i in 0 ..< h.count {
		if i == anchor do anchor_old, anchor_y = old_y, y
		row: List_Row
		have := j < len(h.rows) && h.rows[j].index == i
		if have {
			row = h.rows[j]
			j += 1
		}
		// Where the row shows against the window: above the anchor as before, from it on as the
		// anchor's new place puts it.
		at := anchor < 0 || i < anchor ? old_y : anchor_old + (y - anchor_y)
		guess := row_height(h, i, est)
		if remeasure do h.heights[i] = -1
		if !have && at + guess > top && at < bottom {
			row = view_list_build(h, i)
			g_backend.holder_add(h.holder, row.view)
			have = true
		}
		if have && h.heights[i] < 0 {
			h.heights[i] = node_height_for(row.node, width)
			measured += 1
			measured_sum += h.heights[i]
		}
		row_h := row_height(h, i, est)
		if have {
			if at + row_h < top - LIST_DROP || at > bottom + LIST_DROP {
				view_list_drop(row, h.holder)
			} else {
				row.y = y
				append(kept, row)
			}
		}
		old_y += guess
		y += row_h
	}
	for r in h.rows[j:] do view_list_drop(r, h.holder) // past the count (not expected)
	h.rows, h.spare = h.spare, h.rows
	if y != h.total && h.list.on_scroll != nil && h.tell == nil { // after the layout: the app may reload
		h.tell = timer_start(0, proc(user: rawptr) {
			h := (^View_List_State)(user)
			h.tell = nil // timer_fire frees it
			if scope_live(h.scope) do view_list_scrolled(h)
		}, h)
	}
	h.total = y
	if h.est <= 0 && h.list.estimate <= 0 && measured > 0 do h.est = measured_sum / f64(measured) // fixed from now: rows counted at it stay where they are
	if anchor >= 0 && off > 0 && anchor_y + into != off {
		off = anchor_y + into
		sh.offset = off // scroll_place applies it once the content has its new height
		sh.pending = true
	}
	if h.list.sticky != nil do view_list_pin(h, off)
	return h.total
}

// The pinned header for offset `off`: the last header that starts above the top, pushed up by the
// next one; none while the first header still shows whole.
@(private = "file")
view_list_pin :: proc(h: ^View_List_State, off: f64) {
	est := view_list_estimate(h)
	want, next := -1, max(f64)
	y: f64
	for i in 0 ..< h.count {
		if h.headers[i] {
			if y >= off {
				next = y
				break
			}
			want = i
		}
		y += row_height(h, i, est)
	}
	if want != h.pinned.index {
		view_list_unpin(h)
		if want >= 0 {
			h.pinned = view_list_build(h, want)
			g_backend.holder_add(h.pin, h.pinned.view)
		}
	}
	shown := want >= 0
	if shown {
		h.pin_h = h.heights[want] >= 0 ? h.heights[want] : node_height_for(h.pinned.node, h.width)
		h.pin_top = min(0, next - off - h.pin_h)
		place := Overlay_Place{h = .Fill, v = .Start, height = max(h.pin_h + h.pin_top, 0)}
		if place != h.pin_place {
			h.pin_place = place
			overlay_put(h.overlay, h.pin, place, false)
		}
		if place.height <= 0 do shown = false
	}
	if shown != h.pin_shown {
		h.pin_shown = shown
		view_hide(h.pin, !shown)
	}
}

// Node_List's frames: each built row at its top, as wide as the list and as tall as measured.
@(private)
view_list_place :: proc(h: ^View_List_State, width: f64, pin: bool) {
	if pin {
		if h.pinned.index >= 0 do node_place(h.pinned.node, {0, h.pin_top, width, h.pin_h})
		return
	}
	for r in h.rows do node_place(r.node, {0, r.y, width, h.heights[r.index]})
}
