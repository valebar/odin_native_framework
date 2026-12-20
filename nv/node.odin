#+private
package nv

// The core's layout, Flutter-style: natural sizes bottom-up, then frames top-down. Backends only measure leaves and put each view at its node's `rect`.

Rect :: struct {
	x, y, w, h: f64,
}

Node :: struct {
	view:   View,
	hidden: bool,   // takes no space and is not placed
	slot:   Rect,   // what the parent gave, in the parent view's space
	rect:   Rect,   // where `view` goes, in the parent view's space (a Container's lacks the margin)
	placed: Maybe(Rect), // what the backend last got (view_place)
	kind:   Node_Kind,
}

Node_Kind :: union {
	Node_Leaf,
	Node_Flex,
	Node_Box,
	Node_Overlay,
	Node_Builder,
	Node_Scroll,
	Node_List,
}

// A view with a measured natural size (label, input, button, image), or none (list, canvas).
Node_Leaf :: struct {
	natural: [2]f64,
	measure: proc(n: ^Node) -> [2]f64, // nil: `natural` as set
	user:    rawptr,
	stale:   bool, // measure again before the next use
	wrap:    proc(n: ^Node, width: f64) -> f64, // the height at a width (a wrapping label); nil: natural.y
	wrap_at: [2]f64, // the last width asked and its height, until stale
	input:   ^Input_State, // an Input's leaf (scroll_reveal_focused)
}

// Row / Column: flex 0 hugs its natural size, flex > 0 shares the spare main axis by weight, the
// cross axis stretches; a hidden child drops out with its spacing.
Node_Flex :: struct {
	axis:     Axis,
	spacing:  f64,
	children: []Node_Child,
}

Node_Child :: struct {
	node: ^Node,
	flex: int,
}

// Container: the view is the border box; the child fills it inside the border and padding.
Node_Box :: struct {
	c:     ^Container, // margins are never negative (container_create)
	child: ^Node,      // nil: none
}

// Stack / the Scaffold's overlay: `base` fills it, each layer sits at its place, in paint order.
Node_Overlay :: struct {
	base:   ^Node,
	layers: [dynamic]Node_Layer,
}

Node_Layer :: struct {
	node:  ^Node,
	place: Overlay_Place,
}

// Layout: `sized` hears the slot before the child fills it.
Node_Builder :: struct {
	child: ^Node,
	sized: proc(user: rawptr, w, h: f64),
	user:  rawptr,
}

// Scroll: the child at its height for the width in the content space the backend scrolls.
Node_Scroll :: struct {
	h:     ^Scroll_State,
	child: ^Node,
}

// A View_List's holder: its built rows (pin: the pinned header's holder, that one row).
Node_List :: struct {
	h:   ^View_List_State,
	pin: bool,
}

// The natural size, margins included; 0 for a hidden node.
node_natural :: proc(n: ^Node) -> (out: [2]f64) {
	if n == nil || n.hidden do return
	switch &k in n.kind {
	case Node_Leaf:
		if k.stale && k.measure != nil do k.natural = k.measure(n)
		k.stale = false
		out = k.natural
	case Node_Flex:
		main := int(k.axis)
		shown := 0
		for c in k.children {
			if c.node == nil || c.node.hidden do continue
			m := node_natural(c.node)
			out[main] += m[main] + (shown > 0 ? k.spacing : 0)
			out[1 - main] = max(out[1 - main], m[1 - main])
			shown += 1
		}
	case Node_Box:
		c := k.c
		child := node_natural(k.child)
		ins := box_insets(c)
		out.x = c.width > 0 ? c.width : max(c.min_width, child.x + ins.left + ins.right)
		out.y = c.height > 0 ? c.height : max(c.min_height, child.y + ins.top + ins.bottom)
		out += {c.margin.left + c.margin.right, c.margin.top + c.margin.bottom}
	case Node_Overlay:
		out = node_natural(k.base)
		for l in k.layers {
			p := l.place
			if !p.sizes || l.node.hidden do continue
			natural := node_natural(l.node)
			w := p.h != .Fill && p.width > 0 ? p.width : natural.x
			h := p.v != .Fill && p.height > 0 ? p.height : natural.y
			out.x = max(out.x, w + p.margin.left + p.margin.right)
			out.y = max(out.y, h + p.margin.top + p.margin.bottom)
		}
	case Node_Builder:
		out = node_natural(k.child)
	case Node_Scroll:
		out = node_natural(k.child)
		if k.h.scroll.max_height > 0 do out.y = min(out.y, k.h.scroll.max_height)
	case Node_List:
		out.y = k.pin ? 0 : k.h.total
	}
	return
}

// The height `n` needs at `width`, margins included: its natural height, except where a wrapping
// label inside gets taller as it gets narrower (Flutter's height for a width).
node_height_for :: proc(n: ^Node, width: f64) -> f64 {
	if n == nil || n.hidden do return 0
	switch &k in n.kind {
	case Node_Leaf:
		if k.wrap == nil do return node_natural(n).y
		if k.stale {
			node_natural(n)
			k.wrap_at = {-1, 0}
		}
		if k.wrap_at.x != width do k.wrap_at = {width, k.wrap(n, max(width, 0))}
		return k.wrap_at.y
	case Node_Flex:
		if k.axis == .Vertical {
			out: f64
			shown := 0
			for c in k.children {
				if c.node == nil || c.node.hidden do continue
				out += node_height_for(c.node, width) + (shown > 0 ? k.spacing : 0)
				shown += 1
			}
			return out
		}
		out: f64
		widths := flex_lengths(&k, width)
		for c, i in k.children do if c.node != nil && !c.node.hidden do out = max(out, node_height_for(c.node, widths[i]))
		return out
	case Node_Box:
		c := k.c
		ins := box_insets(c)
		h := c.height > 0 ? c.height : max(c.min_height, node_height_for(k.child, (c.width > 0 ? c.width : width - c.margin.left - c.margin.right) - ins.left - ins.right) + ins.top + ins.bottom)
		return h + c.margin.top + c.margin.bottom
	case Node_Overlay:
		out := node_height_for(k.base, width)
		for l in k.layers {
			p := l.place
			if !p.sizes || l.node.hidden do continue
			w := p.h != .Fill && p.width > 0 ? p.width : width - p.margin.left - p.margin.right
			h := p.v != .Fill && p.height > 0 ? p.height : node_height_for(l.node, w)
			out = max(out, h + p.margin.top + p.margin.bottom)
		}
		return out
	case Node_Builder:
		return node_height_for(k.child, width)
	case Node_Scroll:
		w := k.h.list != nil ? max(width - g_backend.scroll_bar_width(), 0) : width // scroll_place's
		h := node_height_for(k.child, w)
		return k.h.scroll.max_height > 0 ? min(h, k.h.scroll.max_height) : h
	case Node_List:
		return k.pin ? 0 : view_list_measure(k.h, width)
	}
	return 0
}

// Gives `n` its slot and places what is inside, in its own view's space. Hidden nodes keep their
// last frames.
node_place :: proc(n: ^Node, slot: Rect) {
	if n == nil || n.hidden do return
	n.slot, n.rect = slot, slot
	if box, ok := n.kind.(Node_Box); ok do n.rect = rect_inset(slot, box.c.margin)
	if n.view != nil && n.placed != n.rect { // parents before children
		n.placed = n.rect
		g_backend.view_place(n.view, n.rect)
	}
	switch &k in n.kind {
	case Node_Leaf:
	case Node_Flex:
		flex_place(&k, slot.w, slot.h)
	case Node_Box:
		if k.child != nil do node_place(k.child, rect_inset({0, 0, n.rect.w, n.rect.h}, box_insets(k.c)))
	case Node_Overlay:
		node_place(k.base, {0, 0, slot.w, slot.h})
		for l in k.layers {
			if l.node.hidden do continue
			p := l.place
			natural: [2]f64
			if (p.h != .Fill && p.width <= 0) || (p.v != .Fill && p.height <= 0) do natural = node_natural(l.node)
			x, w := overlay_span(p.h, p.margin.left, slot.w - p.margin.right, p.width, natural.x)
			if p.v != .Fill && p.height <= 0 do natural.y = node_height_for(l.node, w) // at its width
			y, h := overlay_span(p.v, p.margin.top, slot.h - p.margin.bottom, p.height, natural.y)
			node_place(l.node, {x, y, w, h})
		}
	case Node_Builder:
		if k.sized != nil do k.sized(k.user, slot.w, slot.h)
		node_place(k.child, {0, 0, slot.w, slot.h})
	case Node_Scroll:
		scroll_place(k.h, k.child, slot.w, slot.h)
	case Node_List:
		view_list_place(k.h, slot.w, k.pin)
	}
}

// The child at its height for the width, narrower by a classic scroll bar when it overflows; the
// backend hears only a change of the content or viewport size.
@(private = "file")
scroll_place :: proc(h: ^Scroll_State, child: ^Node, w, vh: f64) {
	// The keyboard came up or grew since the viewport last changed (Flutter's didChangeMetrics).
	shrunk := vh < h.viewport.y && g_keyboard_inset > h.keyboard
	if vh != h.viewport.y do h.keyboard = g_keyboard_inset
	cw := w
	if h.list != nil {
		h.list.vh = vh // which rows it builds
		cw = max(w - g_backend.scroll_bar_width(), 0) // a list overflows: no width that changes with its rows
	}
	ch := node_height_for(child, cw)
	if ch > vh && h.list == nil {
		if bar := g_backend.scroll_bar_width(); bar > 0 {
			cw = max(w - bar, 0)
			ch = node_height_for(child, cw)
		}
	}
	if h.content != {cw, ch} || h.viewport != {w, vh} {
		h.content, h.viewport = {cw, ch}, {w, vh}
		g_backend.scroll_update(h, {.Content})
	}
	if h.pending do scroll_apply_offset(h)
	node_place(child, {0, 0, cw, ch})
	if shrunk do scroll_reveal_focused(h, child)
}

// Scrolls the focused input in the content into the viewport.
@(private = "file")
scroll_reveal_focused :: proc(h: ^Scroll_State, child: ^Node) {
	r, found := focused_input_rect(child, {})
	if !found do return
	top := g_backend.scroll_offset(h)
	y := top
	if r.y + r.h > y + h.viewport.y do y = r.y + r.h - h.viewport.y
	if r.y < y do y = r.y // a field taller than the viewport shows its top
	if y == top do return
	h.offset = y
	scroll_apply_offset(h)
}

// The focused input's rect in the content's space, its node's rects summed down from `n` (in a
// nested Scroll, what of it shows there).
@(private = "file")
focused_input_rect :: proc(n: ^Node, origin: [2]f64) -> (Rect, bool) {
	if n == nil || n.hidden do return {}, false
	at := origin + {n.rect.x, n.rect.y}
	switch k in n.kind {
	case Node_Leaf:
		if k.input != nil && input_has_focus(k.input) do return {at.x, at.y, n.rect.w, n.rect.h}, true
	case Node_Flex:
		for c in k.children do if r, ok := focused_input_rect(c.node, at); ok do return r, true
	case Node_Box:
		return focused_input_rect(k.child, at)
	case Node_Overlay:
		if r, ok := focused_input_rect(k.base, at); ok do return r, true
		for l in k.layers do if r, ok := focused_input_rect(l.node, at); ok do return r, true
	case Node_Builder:
		return focused_input_rect(k.child, at)
	case Node_Scroll:
		r, ok := focused_input_rect(k.child, at - {0, g_backend.scroll_offset(k.h)})
		if !ok do return {}, false
		top := clamp(r.y, at.y, at.y + k.h.viewport.y)
		bottom := clamp(r.y + r.h, at.y, at.y + k.h.viewport.y)
		return {r.x, top, r.w, bottom - top}, true
	case Node_List:
		if k.pin do return {}, false
		for row in k.h.rows do if r, ok := focused_input_rect(row.node, at); ok do return r, true
	}
	return {}, false
}

@(private = "file")
flex_place :: proc(k: ^Node_Flex, w, h: f64) {
	size := [2]f64{w, h}
	main := int(k.axis)
	cross := 1 - main
	lengths := flex_lengths(k, size[main], size[cross])
	pos: f64
	for c, i in k.children {
		if c.node == nil || c.node.hidden do continue
		origin, extent: [2]f64
		origin[main] = pos
		extent[main] = lengths[i]
		extent[cross] = size[cross]
		node_place(c.node, {origin.x, origin.y, extent.x, extent.y})
		pos += lengths[i] + k.spacing
	}
}

// Each child's main-axis length in `main` (temp): flex 0 its natural length (a Column's children
// at the `cross` width, so a wrapping label is as tall as its lines), the rest shared by weight.
flex_lengths :: proc(k: ^Node_Flex, main_size: f64, cross_size: f64 = -1) -> []f64 {
	main := int(k.axis)
	lengths := make([]f64, len(k.children), context.temp_allocator)
	shown, total := 0, 0
	used: f64
	for c, i in k.children {
		if c.node == nil || c.node.hidden do continue
		if shown > 0 do used += k.spacing
		shown += 1
		if c.flex > 0 {
			total += c.flex
		} else {
			lengths[i] = k.axis == .Vertical && cross_size >= 0 ? node_height_for(c.node, cross_size) : node_natural(c.node)[main]
			used += lengths[i]
		}
	}
	spare := max(main_size - used, 0)
	spent: f64
	so_far := 0
	for c, i in k.children {
		if c.node == nil || c.node.hidden || c.flex <= 0 do continue
		so_far += c.flex // cumulative, so the parts always add up to `spare`
		end := spare * f64(so_far) / f64(total)
		lengths[i] = end - spent
		spent = end
	}
	return lengths
}

// One axis of an overlay layer between `start` and `end`: `size`, else `natural` but no more than
// fits (Android's WRAP_CONTENT, GTK's overlay); Fill stretches.
@(private = "file")
overlay_span :: proc(a: Align, start, end, size, natural: f64) -> (pos, length: f64) {
	avail := max(end - start, 0)
	length = a == .Fill ? avail : (size > 0 ? size : min(natural, avail))
	switch a {
	case .Start, .Fill: pos = start
	case .Center:       pos = start + (avail - length) / 2
	case .End:          pos = end - length
	}
	return
}

// A Container's border and padding per side.
@(private = "file")
box_insets :: proc(c: ^Container) -> Insets {
	b := c.border_width
	p := c.padding
	return {b + p.left, b + p.top, b + p.right, b + p.bottom}
}

rect_inset :: proc(r: Rect, i: Insets) -> Rect {
	return {r.x + i.left, r.y + i.top, max(r.w - i.left - i.right, 0), max(r.h - i.top - i.bottom, 0)}
}

// ---- the widgets' nodes ----

// Every widget's node by its view; the node lives in the widget's scope, which unregisters it.
g_nodes: map[View]^Node
g_layout_dirty: bool // a node changed: the outermost callback_exit lays out again (layout_flush)

// Registers `v`'s node in the current scope.
node_new :: proc(v: View, kind: Node_Kind) -> ^Node {
	n := scope_new_in(Node)
	n^ = {view = v, kind = kind}
	g_nodes[v] = n
	scope_on_dispose(node_dispose, n)
	g_layout_dirty = true
	return n
}

@(private = "file")
node_dispose :: proc(data: rawptr) {
	n := (^Node)(data)
	if g_nodes[n.view] == n do delete_key(&g_nodes, n.view) // a new view may have its handle's value
}

// A leaf the backend measures (view_measure).
node_new_measured :: proc(v: View) -> ^Node {
	return node_new(v, Node_Leaf{measure = node_backend_measure, stale = true})
}

node_backend_measure :: proc(n: ^Node) -> [2]f64 {
	return g_backend.view_measure(n.view)
}

// `v`'s node; a view nv didn't make becomes a measured leaf.
node_of :: proc(v: View) -> ^Node {
	if v == nil do return nil
	if n, ok := g_nodes[v]; ok do return n
	return node_new_measured(v)
}

// `v`'s content changed its natural size.
node_remeasure :: proc(v: View) {
	n := g_nodes[v]
	if n == nil do return
	if leaf, ok := &n.kind.(Node_Leaf); ok do leaf.stale = true
	g_layout_dirty = true
}

node_set_hidden :: proc(v: View, hidden: bool) {
	if n := node_of(v); n != nil && n.hidden != hidden {
		n.hidden = hidden
		g_layout_dirty = true
	}
}

// An overlay's child added above the others, or placed again.
node_overlay_place :: proc(o: ^Node, child: View, place: Overlay_Place, add: bool) {
	k := &o.kind.(Node_Overlay)
	g_layout_dirty = true
	if add {
		append(&k.layers, Node_Layer{node_of(child), place})
		return
	}
	for &l in k.layers do if l.node.view == child do l.place = place
}

// The top page (at the size its backend gave), its bar views (at their natural size) and its shown
// dialogs, again while that changes something (an on_layout answer), at most LAYOUT_MAX_PASSES
// times. The pages below wait until they are on top again (nav_finish_pop). Only once the
// backend places views.
layout_flush :: proc() {
	if !g_backend.core_layout || len(g_nav) == 0 {
		g_layout_dirty = false
		return
	}
	for _ in 0 ..< LAYOUT_MAX_PASSES {
		if !g_layout_dirty || len(g_nav) == 0 do break
		g_layout_dirty = false
		top := g_nav[len(g_nav) - 1]
		if top.root == nil do break // still building
		if top.size.x <= 0 || top.size.y <= 0 do break // the backend hasn't sized it yet
		node_place(node_of(top.root), {0, 0, top.size.x, top.size.y})
		if layout_top_moved(top) do continue // on_layout pushed or popped: `top` may be freed
		if !top.bar_hidden { // a hidden bar would measure its views as 0 × 0
			for v in ([]View{top.bar_leading, top.bar_trailing}) {
				if v == nil do continue
				n := node_of(v)
				natural := node_natural(n)
				if g_backend.bar_view_height > 0 do natural.y = min(natural.y, g_backend.bar_view_height)
				node_place(n, {0, 0, natural.x, natural.y})
				if layout_top_moved(top) do break
			}
			if layout_top_moved(top) do continue
		}
		for d in g_dialogs {
			if d.page != top || d.hidden || d.body == nil do continue
			body := node_of(d.body)
			w := max(min(dialog_width(d), top.size.x - 2 * DIALOG_EDGE), 0)
			n := len(g_dialogs)
			node_place(body, {0, 0, w, node_height_for(body, w)})
			if len(g_dialogs) < n do g_layout_dirty = true // on_layout closed one: the next moved down, unvisited
			if layout_top_moved(top) do break
		}
	}
}

// The page `layout_flush` is placing is no longer the top: another pass lays out the new one.
@(private = "file")
layout_top_moved :: proc(top: ^Page_State) -> bool {
	if len(g_nav) > 0 && g_nav[len(g_nav) - 1] == top do return false
	g_layout_dirty = true
	return true
}

// Every leaf measures again (a font arrived).
node_remeasure_all :: proc() {
	for _, n in g_nodes {
		if leaf, ok := &n.kind.(Node_Leaf); ok && leaf.measure != nil do leaf.stale = true
	}
	g_layout_dirty = true
}

// A page the platform shows before it is the top (iOS's swipe back reveals the page below): its
// size, and its root laid out now rather than once it is the top.
nav_layout_shown :: proc(e: ^Page_State, width, height: f64) {
	e.size = {width, height}
	if e.root == nil || width <= 0 || height <= 0 do return
	callback_enter()
	defer callback_exit()
	node_place(node_of(e.root), {0, 0, width, height})
}

// The backend's size for a page's root view (points / dp), whenever it may have changed.
nav_layout_notify :: proc(e: ^Page_State, width, height: f64) {
	if e.size == {width, height} do return
	e.size = {width, height}
	g_layout_dirty = true
	callback_enter()
	callback_exit()
}
