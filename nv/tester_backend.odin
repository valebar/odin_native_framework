#+build !js
#+private
package nv

// The widget tester's headless backend (the public side is tester.odin): no window and no
// platform, but the core's real layout, so views have frames, rects and hit tests. Views are Tvs
// in their scope, linked into a tree as the backend hears of children (Row / Column, Container,
// Layout, overlays, pages, dialog cards, the bar's slots). Time is a fake clock that only
// tester_pump moves (the core's clock_tick reads it too); post_main / post_after, the SnackBar's
// timer and the answers to downloads wait on it. Fingers (tester_press) press, pinch and scroll. A canvas draws once per frame (tester_frame) while it is
// dirty: on_draw runs with the draw procs going nowhere (g_draw_mock), so draw_text and
// auto_region still record for automation_snapshot.
//
// The window is the tester's size; the bar (TESTER_BAR high, hidden with the page's) sits over
// the top page; a dialog card is centred over the page area and a modal scrim covers the window.
// Besides what automation lists everywhere (labels, buttons, fields, canvas items, tags), the
// headless chrome reports the bar (AppBar, its title, back / menu, actions), list rows (ListView,
// ListTile and its texts), the FAB and the tabs.
//
// Leaves measure like the mock: 8 points per character by 20 per line for a label, a button 16
// wider and 32 high, a field 120 × 28, the FAB 56 (an extended one 8 per character + 48 by 48), the
// tab bar 56 high; canvas text 8 per byte by the style's size (measure_text).

import "base:builtin"
import "base:runtime"
import "core:fmt"
import "core:math"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:time"

TESTER_BAR    :: 56.0 // the bar's height
TESTER_BUTTON :: 48.0 // a bar button's width and height

Tv_Kind :: enum u8 {
	View, Label, Button, Input, Canvas, Image, List, Scroll, Row, Fab, Tabbar, Tab, Overlay_Scrim,
	Toggle, Select, Slider, Segmented,
	Page, Card, Dialog_Scrim,                         // parentless layers (tv_layer)
	Bar, Bar_Back, Bar_Menu, Bar_Action, Bar_Slot,    // the tester's own (nv_heap)
}

// A headless view. A scope's Tvs live in its arena and go with its disposers; rows, tabs and the
// bar are nv_heap.
Tv :: struct {
	kind:     Tv_Kind,
	ptr:      rawptr, // the widget's state, overlay, FAB, tab bar, page or dialog; nil once a page / dialog left
	parent:   ^Tv,
	children: [dynamic]^Tv, // paint order
	rect:     Rect,   // in the parent's space (view_place)
	index:    int,    // a row's or a tab's
	scroll:   f64,    // a list's or a Scroll's offset
	text:     string, // an input's text (nv_heap)
	hidden:   bool,
	dirty:    bool,   // a canvas: draw at the next frame
	heap:     bool,
}

Tester_Work :: struct {
	due:     i64, // fake ms
	seq:     int,
	timer:   ^Timer,
	fetch:   ^Fetch,
	publish: ^Publish_Request,
	retire:  ^Scope, // a popped page's or a closed dialog's (Tester_Retire.Later)
}

g_headless: struct {
	size:       [2]f64,
	dark:       bool,
	accent:     Color,
	assets:     string, // nv_heap
	http:       proc(user: rawptr, url: string) -> (status: int, body: []u8),
	http_request: proc(user: rawptr, r: Tester_Request) -> (status: int, body: []u8),
	http_user:  rawptr,
	retire:     Tester_Retire,
	retire_ms:  int,
	overflow:   bool,           // allowed: not checked
	overflowed: [dynamic]^Node, // what the last check found
	views:      [dynamic]^Tv, // the scopes' Tvs, in creation order
	focus:      View,
	now:        i64,
	seq:        int,
	lock:       sync.Mutex, // work: post_timer comes from any thread
	work:       [dynamic]Tester_Work,
	files:      [dynamic]^File_Request, // until tester_answer_file
	bar:        ^Tv,
	back, menu: ^Tv,
	lead, trail: ^Tv, // the top page's leading / trailing view holders
	actions:    [dynamic]^Tv,
	title:      Rect, // the title's area in the bar
	clipboard:  string, // nv_heap
	url:        string, // nv_heap
	quit:       bool,
	mouse:      bool, // presses are a mouse's (no long-press tooltips), else a finger's
	fingers:    [FINGERS]Finger,
	finger_seq: int,
	pinch:      Tester_Pinch,
	bubble:     struct {
		canvas: ^Canvas_State, // nil: none shown
		text:   string,        // nv_heap
		rect:   [4]f64,        // window points (tip_bubble_box)
	},
}

HEADLESS_BACKEND :: Backend{
	run                 = headless_run,
	nav_push            = headless_nav_push,
	nav_pop             = headless_nav_pop,
	nav_release         = headless_nav_release,
	nav_chrome_changed  = headless_nav_chrome_changed,
	list_init           = proc(h: ^List_State) { h.root = View(tv_new(.List, h)) },
	list_reload         = proc(h: ^List_State) {}, // rows are read when looked at (headless_sync)
	flex_create         = headless_flex_create,
	container_init      = proc(h: ^Container_State) { h.root = tv_holder(h.container.child) },
	container_update    = proc(h: ^Container_State, parts: Container_Parts) {},
	layout_init         = proc(h: ^Layout_State) { h.root = tv_holder(h.layout.child) },
	scroll_init         = headless_scroll_init,
	scroll_set_child    = proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
		tv_detach(tv_of(old))
		tv_attach((^Tv)(h.native), tv_of(h.scroll.child))
		headless_retire(old_scope)
	},
	scroll_update       = proc(h: ^Scroll_State, parts: Scroll_Parts) {
		t := tv_of(h.root)
		old := t.scroll
		if .Offset in parts do t.scroll = h.offset
		headless_scroll_by(t, 0, old)
	},
	scroll_offset       = proc(h: ^Scroll_State) -> f64 { return tv_of(h.root).scroll },
	scroll_bar_width    = proc() -> f64 { return 0 }, // overlaid, as on phones
	label_init          = proc(h: ^Label_State) { h.root = View(tv_new(.Label, h)) },
	label_update        = proc(h: ^Label_State, parts: Label_Parts) {},
	label_measure_wrapped = proc(h: ^Label_State, width: f64) -> f64 {
		cw, lh := headless_label_metrics(h.label.style)
		lines := headless_wrapped_lines(h.label.text, width, cw)
		if h.label.max_lines > 0 do lines = min(lines, h.label.max_lines) // the rest cut, as the backends do
		return lh * f64(lines)
	},
	input_init          = headless_input_init,
	input_text          = proc(h: ^Input_State, allocator := context.allocator) -> string { return strings.clone(tv_of(h.root).text, allocator) },
	input_set_text      = headless_input_set_text,
	input_focus         = proc(h: ^Input_State, select_all: bool) { g_headless.focus = h.root },
	input_unfocus       = proc(h: ^Input_State) { if g_headless.focus == h.root do g_headless.focus = nil },
	input_focused       = proc(h: ^Input_State) -> bool { return g_headless.focus == h.root },
	button_init         = proc(h: ^Button_State) { h.root = View(tv_new(.Button, h)) },
	button_update       = proc(h: ^Button_State, parts: Button_Parts) {},
	toggle_init         = proc(h: ^Toggle_State) { h.root = View(tv_new(.Toggle, h)) },
	toggle_update       = proc(h: ^Toggle_State, parts: Toggle_Parts) {},
	select_init         = proc(h: ^Select_State) { h.root = View(tv_new(.Select, h)) },
	select_update       = proc(h: ^Select_State, parts: Select_Parts) {},
	slider_init         = proc(h: ^Slider_State) { h.root = View(tv_new(.Slider, h)) },
	slider_update       = proc(h: ^Slider_State, parts: Slider_Parts) {},
	segmented_init      = proc(h: ^Segmented_State) { h.root = View(tv_new(.Segmented, h)) },
	segmented_update    = proc(h: ^Segmented_State, parts: Segmented_Parts) {},
	menu_show           = proc(h: ^Menu_State) {}, // the tester reads g_menu (tester_menu_*)
	menu_close          = proc(h: ^Menu_State) {},
	canvas_init         = headless_canvas_init,
	canvas_redraw       = proc(h: ^Canvas_State) { tv_of(h.root).dirty = true },
	canvas_focus        = proc(h: ^Canvas_State) { g_headless.focus = h.root },
	canvas_tooltip      = proc(h: ^Canvas_State, text: string, rect: [4]f64) {},
	canvas_cursor       = proc(h: ^Canvas_State, c: Cursor, over: bool) {},
	tip_bubble          = headless_tip_bubble,
	view_set_tooltip    = proc(v: View, text: string) {},
	render_offscreen    = headless_render_offscreen,
	image_init          = proc(h: ^Image_State) { h.root = View(tv_new(.Image, h)) },
	image_set_bitmap    = proc(h: ^Image_State) {},
	holder_create       = proc() -> View { return View(tv_new(.View)) },
	holder_add          = proc(holder, child: View) { tv_attach(tv_of(holder), tv_of(child)) },
	holder_remove       = proc(holder, child: View, scope: ^Scope) {
		tv_detach(tv_of(child))
		headless_retire(scope)
	},
	bitmap_decode       = headless_bitmap_decode,
	bitmap_free         = proc(b: ^Bitmap) {},
	bitmap_scale        = proc(b: ^Bitmap, w, h: int) -> bool {return true},
	bitmap_rgba         = proc(b: ^Bitmap, pixels: []u8) -> bool {
		if b.native == nil do b.native = rawptr(b)
		return true
	},
	font_load           = proc(f: ^Font, data: []u8) -> bool { return true },
	font_free           = proc(f: ^Font) {},
	text_size           = headless_text_size,
	asset_read          = headless_asset_read,
	fetch_start         = proc(f: ^Fetch) { headless_queue({fetch = f}, 0) },
	open_url            = proc(url: string) -> bool { headless_keep(&g_headless.url, url); return true },
	open_settings       = proc(actions: []string) -> bool { return false },
	clipboard_set       = proc(text: string) -> bool { headless_keep(&g_headless.clipboard, text); return true },
	quit                = proc() { g_headless.quit = true },
	immersive_changed   = proc() {},
	file_request        = proc(r: ^File_Request) { append_auto(&g_headless.files, r) },
	file_publish        = proc(r: ^Publish_Request) { headless_queue({publish = r}, 0) },
	dialog_show         = headless_dialog_show,
	dialog_close        = headless_dialog_close,
	dialog_set_hidden   = proc(h: ^Dialog_State, hidden: bool) {}, // tv_layer reads h.hidden
	view_set_hidden     = proc(v: View, hidden: bool) { tv_of(v).hidden = hidden },
	core_layout         = true,
	bar_view_height     = TESTER_BUTTON,
	view_place          = headless_view_place,
	view_measure        = headless_view_measure,
	view_set_enabled    = proc(v: View, enabled: bool) {}, // the drawer's scrim takes the pointer
	overlay_init        = proc(h: ^Overlay_Handle) { h.root = tv_holder(h.base) },
	overlay_place       = proc(h: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool) { if add do tv_attach(tv_of(h.root), tv_of(child)) },
	overlay_scrim_init  = proc(h: ^Overlay_Handle) {
		s := tv_new(.Overlay_Scrim, h)
		tv_attach(tv_of(h.root), s)
		h.scrim = View(s)
	},
	fab_init            = proc(h: ^Fab_Handle) { h.root = View(tv_new(.Fab, h)) },
	tabbar_init         = headless_tabbar_init,
	tabbar_select       = proc(h: ^Tabbar_Handle) {}, // the tabs read h.selected
	post_delayed        = proc(ms: int, t: ^Timer) { headless_queue({timer = t}, ms) },
	post_timer          = proc(t: ^Timer) { headless_queue({timer = t}, 0) },
	theme_system_dark   = proc() -> bool { return g_headless.dark },
	theme_system_accent = proc() -> Color { return g_headless.accent },
	theme_apply_mode    = proc() {},
	theme_recolor       = proc() {},
}

HEADLESS_AUTO :: Auto_Backend{
	window     = proc() -> [4]f64 { return {0, 0, g_headless.size.x, g_headless.size.y} },
	rect       = headless_rect,
	hit        = headless_hit,
	within     = headless_within,
	parent     = proc(v: View) -> View { t := tv_of(v); return t == nil ? nil : View(t.parent) },
	chrome     = headless_chrome,
	chrome_tap = headless_chrome_tap,
	focused    = proc() -> View { return g_headless.focus },
	png        = proc(scale: f64, allocator: runtime.Allocator) -> ([]u8, int, int, bool) { return nil, 0, 0, false },
}

headless_draw :: proc(format: string, args: ..any) {}

headless_begin :: proc(size: [2]f64, o: Tester_Options) {
	g_headless = {size = size, dark = o.system_dark, accent = o.system_accent, http = o.http, http_request = o.http_request, http_user = o.http_user,
		retire = o.retire, retire_ms = max(o.retire_ms, 0), overflow = o.allow_overflow, mouse = o.mouse}
	g_headless.assets = strings.clone(o.assets, nv_heap())
	bar := tv_heap(.Bar, nil)
	g_headless.bar = bar
	g_headless.back = tv_heap(.Bar_Back, bar)
	g_headless.menu = tv_heap(.Bar_Menu, bar)
	g_headless.lead = tv_heap(.Bar_Slot, bar)
	g_headless.trail = tv_heap(.Bar_Slot, bar)
}

// What core_teardown left: answers still waiting (a download started by an on_pop) reach nobody,
// timers are only freed.
headless_end :: proc() {
	for len(g_headless.files) > 0 do file_notify(builtin.pop(&g_headless.files), .Cancelled) // detached by the pops: silent
	for len(g_headless.work) > 0 {
		w := builtin.pop(&g_headless.work)
		switch {
		case w.timer != nil:
			w.timer.cancelled = true
			timer_fire(w.timer)
		case w.fetch != nil:
			w.fetch.on_done, w.fetch.on_load = nil, nil
			fetch_notify(w.fetch)
		case w.publish != nil:
			w.publish.on_done = nil
			publish_notify(w.publish, .Failed, "")
		case w.retire != nil:
			scope_retire(w.retire)
		}
	}
	tv_free(g_headless.bar) // first: its children's parent links go
	for a in g_headless.actions do tv_free(a)
	for t in ([]^Tv{g_headless.back, g_headless.menu, g_headless.lead, g_headless.trail}) do tv_free(t)
	delete(g_headless.actions)
	delete(g_headless.work)
	delete(g_headless.files)
	delete(g_headless.overflowed)
	delete(g_headless.views)
	delete(g_headless.assets, nv_heap())
	delete(g_headless.clipboard, nv_heap())
	delete(g_headless.url, nv_heap())
	delete(g_headless.bubble.text, nv_heap())
	g_headless = {}
}

// The core's clock (g_clock) while a tester runs: the fake one, a second in at its start.
headless_clock :: proc() -> time.Tick {
	return {_nsec = (g_headless.now + 1000) * 1_000_000}
}

headless_keep :: proc(s: ^string, text: string) {
	delete(s^, nv_heap())
	s^ = strings.clone(text, nv_heap())
}

// ---- views ----

tv_of :: proc "contextless" (v: View) -> ^Tv {
	return (^Tv)(rawptr(v))
}

tv_new :: proc(kind: Tv_Kind, ptr: rawptr = nil) -> ^Tv {
	t := scope_new_in(Tv)
	t^ = {kind = kind, ptr = ptr}
	t.children.allocator = nv_heap()
	append_auto(&g_headless.views, t)
	scope_on_dispose(tv_release, t)
	return t
}

tv_heap :: proc(kind: Tv_Kind, parent: ^Tv, index := 0) -> ^Tv {
	t := new(Tv, nv_heap())
	t^ = {kind = kind, index = index, heap = true}
	t.children.allocator = nv_heap()
	tv_attach(parent, t)
	return t
}

// A view holding `child` (a Container, a Layout, an overlay's base).
tv_holder :: proc(child: View) -> View {
	t := tv_new(.View)
	tv_attach(t, tv_of(child))
	return View(t)
}

tv_attach :: proc(parent, child: ^Tv) {
	if parent == nil || child == nil do return
	tv_detach(child)
	child.parent = parent
	append(&parent.children, child)
}

tv_detach :: proc(child: ^Tv) {
	p := child.parent
	if p == nil do return
	if i, ok := slice.linear_search(p.children[:], child); ok do ordered_remove(&p.children, i)
	child.parent = nil
}

// A scope's disposer: its children outlive it when they are another scope's (a dialog's content).
tv_release :: proc(data: rawptr) {
	t := (^Tv)(data)
	tv_detach(t)
	for c in t.children {
		c.parent = nil
		if c.heap do tv_free(c)
	}
	delete(t.children)
	delete(t.text, nv_heap())
	if g_headless.focus == View(t) do g_headless.focus = nil
	#reverse for v, i in g_headless.views do if v == t {
		ordered_remove(&g_headless.views, i)
		break
	}
}

tv_free :: proc(t: ^Tv) {
	tv_detach(t) // a bar action's slot would dangle in the bar
	for c in t.children do c.parent = nil
	delete(t.children)
	free(t, nv_heap())
}

// A Scroll: its content holder (h.native) holds the child and sits at minus the offset.
headless_scroll_init :: proc(h: ^Scroll_State) {
	t := tv_new(.Scroll, h)
	content := tv_new(.View)
	tv_attach(t, content)
	tv_attach(content, tv_of(h.scroll.child))
	h.native = content
	h.root = View(t)
}

// Moves a Scroll's content by `dy` (positive: what is below), clamped to it; an offset that moved
// from `old` is reported, as the platforms do.
headless_scroll_by :: proc(t: ^Tv, dy: f64, old: Maybe(f64) = nil) {
	h := (^Scroll_State)(t.ptr)
	from := old.? or_else t.scroll
	t.scroll = clamp(t.scroll + dy, 0, max(h.content.y - h.viewport.y, 0))
	(^Tv)(h.native).rect = {0, -t.scroll, h.content.x, h.content.y}
	if t.scroll != from do scroll_scrolled(h)
}

// A window point in view v's box (a Scroll's: its viewport).
finger_view_local :: proc(v: View, p: [2]f64) -> [2]f64 {
	r, _ := headless_rect(v)
	return {p.x - r[0], p.y - r[1]}
}

headless_flex_create :: proc(f: Flex) -> View {
	t := tv_new(.View)
	for c in f.children do tv_attach(t, tv_of(c.view))
	return View(t)
}

headless_input_init :: proc(h: ^Input_State) {
	t := tv_new(.Input, h)
	t.text = strings.clone(h.input.text, nv_heap())
	h.root = View(t)
}

// Silent, as the core wants it (the platforms that report a set as an edit are kept quiet by it).
headless_input_set_text :: proc(h: ^Input_State, text: string) {
	headless_keep(&tv_of(h.root).text, text)
}

headless_canvas_init :: proc(h: ^Canvas_State) {
	t := tv_new(.Canvas, h)
	t.dirty = true
	h.root = View(t)
}

headless_render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool {
	h := Canvas_State{}
	p := Painter{h = &h}
	offscreen_draw(&p, draw, user)
	return true // transparent: nothing is rasterized here
}

// The size from the header (imagesize.odin); nothing is decoded.
headless_bitmap_decode :: proc(b: ^Bitmap, data: []u8) -> bool {
	w, h, ok := image_size(data)
	if !ok do return false
	b.width, b.height = w, h
	b.native = rawptr(b)
	return true
}

// An absolute path, or one relative to the tester's assets directory.
headless_asset_read :: proc(path: string, allocator := context.allocator) -> []u8 {
	full := path
	if !os.is_absolute_path(path) {
		if g_headless.assets == "" do return nil
		full, _ = os.join_path({g_headless.assets, path}, context.temp_allocator)
	}
	data, err := os.read_entire_file(full, allocator)
	return err == nil ? data : nil
}

headless_tabbar_init :: proc(h: ^Tabbar_Handle) {
	t := tv_new(.Tabbar, h)
	for _, i in h.tabs do tv_heap(.Tab, t, i)
	h.root = View(t)
}

headless_view_place :: proc(v: View, r: Rect) {
	t := tv_of(v)
	if t.kind == .Canvas && (t.rect.w != r.w || t.rect.h != r.h) do t.dirty = true // a resize repaints
	t.rect = r
	if t.kind == .Tabbar {
		w := r.w / f64(max(len(t.children), 1))
		for c, i in t.children do c.rect = {f64(i) * w, 0, w, r.h}
	}
	if t.parent != nil && t.parent.kind == .Bar_Slot do headless_bar_update()
}

// Lines of 8-point characters broken at `width`.
// A label's character width and line height: 8 plus the letter spacing, and 20 or the line height
// over the size (16 when the style has none).
headless_label_metrics :: proc "contextless" (s: Text_Style) -> (char_width, line_height: f64) {
	char_width, line_height = 8 + s.letter_spacing, 20
	if s.line_height > 0 do line_height = s.line_height * (s.size > 0 ? s.size : 16)
	return
}

headless_wrapped_lines :: proc(text: string, width: f64, char_width: f64 = 8) -> int {
	per := max(int(width / char_width), 1)
	lines := 0
	text := text
	for line in strings.split_lines_iterator(&text) do lines += max((strings.rune_count(line) + per - 1) / per, 1)
	return max(lines, 1)
}

headless_view_measure :: proc(v: View) -> [2]f64 {
	t := tv_of(v)
	#partial switch t.kind {
	case .Label:
		l := (^Label_State)(t.ptr).label
		text := l.text
		width := 0
		for line in strings.split_lines_iterator(&text) do width = max(width, strings.rune_count(line))
		cw, lh := headless_label_metrics(l.style)
		return {cw * f64(width), lh * f64(strings.count(l.text, "\n") + 1)}
	case .Button:
		b := (^Button_State)(t.ptr).button
		if b.kind == .Icon do return {b.icon != .None ? 24 : 8 * f64(strings.rune_count(b.title)), 24} // the content alone
		return {8 * f64(strings.rune_count(b.title)) + 16 + (b.icon != .None ? 24 : 0), 32}
	case .Input:
		lines := (^Input_State)(t.ptr).input.lines
		return {120, lines > 1 ? 20 * f64(lines) + 8 : 28}
	case .Toggle:
		label := (^Toggle_State)(t.ptr).toggle.label
		return {(label != "" ? 8 * f64(strings.rune_count(label)) + 8 : 0) + 40, 32}
	case .Select:
		width := 0
		for o in (^Select_State)(t.ptr).select.options do width = max(width, strings.rune_count(o))
		return {8 * f64(width) + 40, 36}
	case .Slider:
		return {120, 32}
	case .Segmented:
		width := 0
		for o in (^Segmented_State)(t.ptr).segmented.options do width += strings.rune_count(o) * 8 + 24
		return {f64(width), 36}
	case .Fab:
		title := (^Fab_Handle)(t.ptr).fab.title
		return title == "" ? {56, 56} : {8 * f64(strings.rune_count(title)) + 48, 48}
	case .Tabbar:
		return {0, 56}
	}
	return {}
}

// ---- pages, the bar and dialogs ----

headless_run :: proc() {
	callback_enter()
	defer callback_exit()
	theme_start()
	nav_show_root()
}

headless_top :: proc "contextless" () -> ^Page_State {
	return len(g_nav) > 0 ? g_nav[len(g_nav) - 1] : nil
}

headless_bar_height :: proc "contextless" (e: ^Page_State) -> f64 {
	return e.bar_hidden ? 0 : TESTER_BAR
}

// The top page's area in the window: under the bar, above the soft keyboard.
headless_page_area :: proc "contextless" (e: ^Page_State) -> Rect {
	bar := headless_bar_height(e)
	return {0, bar, g_headless.size.x, max(g_headless.size.y - bar - g_keyboard_inset, 0)}
}

// Gives the top page its area's size.
headless_size_top :: proc() {
	e := headless_top()
	if e == nil || e.root == nil do return
	a := headless_page_area(e)
	nav_layout_notify(e, a.w, a.h)
}

headless_nav_push :: proc(e: ^Page_State) {
	page := tv_new(.Page, e) // the page's scope: it is the top
	tv_attach(page, tv_of(e.root))
	e.native = page
	headless_bar_update()
	headless_size_top()
}

headless_nav_pop :: proc(top, below: ^Page_State) -> bool {
	headless_bar_update()
	headless_size_top()
	return true
}

headless_nav_release :: proc(e: ^Page_State) {
	if e.native != nil do (^Tv)(e.native).ptr = nil
	headless_retire(e.scope)
}

// A popped page's or a closed dialog's scope: at once (macOS, Android), or `retire_ms` later on
// the fake clock, from no callback, as GTK after its slide or Windows after DestroyWindow.
headless_retire :: proc(s: ^Scope) {
	if g_headless.retire == .Now || s == nil {
		scope_retire(s)
		return
	}
	headless_queue({retire = s}, g_headless.retire_ms)
}

// Every scope still waiting retires now, in queue order (tester_end).
headless_retire_parked :: proc() {
	parked := make([dynamic]^Scope, context.temp_allocator)
	sync.mutex_lock(&g_headless.lock)
	for i := 0; i < len(g_headless.work); {
		if s := g_headless.work[i].retire; s != nil {
			append(&parked, s)
			ordered_remove(&g_headless.work, i)
		} else {
			i += 1
		}
	}
	sync.mutex_unlock(&g_headless.lock)
	for s in parked do scope_retire(s)
}

headless_nav_chrome_changed :: proc(e: ^Page_State, parts: Chrome_Parts) {
	if e != headless_top() do return
	headless_bar_update()
	if .Bar_Hidden in parts do headless_size_top()
}

// Lays the bar out for the top page: back or menu, the leading view, the title, then from the
// right the actions and before them the trailing view.
headless_bar_update :: proc() {
	g := &g_headless
	top := headless_top()
	if top == nil || g.bar == nil do return
	tv_hold(g.lead, top.bar_leading)
	tv_hold(g.trail, top.bar_trailing)
	for len(g.actions) > len(top.actions) do tv_free(builtin.pop(&g.actions))
	for len(g.actions) < len(top.actions) do append_auto(&g.actions, tv_heap(.Bar_Action, g.bar, len(g.actions)))
	slot := proc(t: ^Tv, x: f64) -> f64 {
		size := len(t.children) > 0 ? [2]f64{t.children[0].rect.w, t.children[0].rect.h} : {}
		t.rect = {x, (TESTER_BAR - size.y) / 2, size.x, size.y}
		return size.x
	}
	x: f64 = 0
	g.back.hidden = len(g_nav) <= 1
	g.menu.hidden = !nav_shows_menu(top)
	for b in ([]^Tv{g.back, g.menu}) do if !b.hidden {
		b.rect = {x, (TESTER_BAR - TESTER_BUTTON) / 2, TESTER_BUTTON, TESTER_BUTTON}
		x += TESTER_BUTTON
	}
	x += slot(g.lead, x)
	right := g.size.x
	#reverse for a, i in g.actions {
		ah := top.actions[i]
		a.ptr = ah
		w := ah.action.icon != .None ? TESTER_BUTTON : 8 * f64(strings.rune_count(ah.action.title)) + 16
		right -= w
		a.rect = {right, (TESTER_BAR - TESTER_BUTTON) / 2, w, TESTER_BUTTON}
	}
	right -= len(g.trail.children) > 0 ? g.trail.children[0].rect.w : 0
	slot(g.trail, right)
	g.title = {x + 16, 0, max(right - x - 32, 0), TESTER_BAR}
}

// Makes `v` the holder's only child (the bar shows the top page's leading / trailing view).
tv_hold :: proc(holder: ^Tv, v: View) {
	for len(holder.children) > 0 {
		c := holder.children[0]
		if View(c) == v do return
		tv_detach(c)
	}
	tv_attach(holder, tv_of(v))
}

headless_dialog_show :: proc(h: ^Dialog_State) {
	card := tv_new(.Card, h) // the dialog's scope
	tv_attach(card, tv_of(h.body))
	h.card = card
	if h.dialog.modal do h.scrim = tv_new(.Dialog_Scrim, h)
}

headless_dialog_close :: proc(h: ^Dialog_State) {
	(^Tv)(h.card).ptr = nil
	if h.scrim != nil do (^Tv)(h.scrim).ptr = nil
	headless_retire(h.scope)
}

// A parentless view's rect in the window, and whether it shows: the top page, the bar over it,
// and the top page's visible dialogs.
tv_layer :: proc(t: ^Tv) -> (r: Rect, shown: bool) {
	top := headless_top()
	if top == nil || (t.ptr == nil && t.kind != .Bar) do return
	size := g_headless.size
	page := headless_page_area(top)
	#partial switch t.kind {
	case .Bar:
		return {0, 0, size.x, TESTER_BAR}, !top.bar_hidden
	case .Page:
		return page, (^Page_State)(t.ptr) == top
	case .Card:
		d := (^Dialog_State)(t.ptr)
		body := len(t.children) > 0 ? t.children[0].rect : Rect{}
		return {(size.x - body.w) / 2, page.y + (page.h - body.h) / 2, body.w, body.h}, d.page == top && !d.hidden
	case .Dialog_Scrim:
		d := (^Dialog_State)(t.ptr)
		return {0, 0, size.x, size.y}, d.page == top && !d.hidden
	}
	return
}

// ---- what automation asks ----

// The window rect of `t`, and whether it shows: in a shown layer, nothing above it hidden, and
// some of it inside every ancestor.
tv_rect :: proc(t: ^Tv) -> (r, clip: Rect, shown: bool) {
	if t == nil || t.hidden do return
	if t.parent == nil {
		r, shown = tv_layer(t)
		return r, r, shown
	}
	pr, pclip, ok := tv_rect(t.parent)
	if !ok do return
	r = {pr.x + t.rect.x, pr.y + t.rect.y, t.rect.w, t.rect.h}
	c := auto_intersect({r.x, r.y, r.w, r.h}, {pclip.x, pclip.y, pclip.w, pclip.h})
	return r, {c[0], c[1], c[2], c[3]}, c[2] > 0 && c[3] > 0
}

headless_rect :: proc(v: View) -> ([4]f64, bool) {
	r, _, shown := tv_rect(tv_of(v))
	return {r.x, r.y, r.w, r.h}, shown
}

headless_within :: proc(inner, outer: View) -> bool {
	if inner == nil || outer == nil do return false
	for t := tv_of(inner).parent; t != nil; t = t.parent do if View(t) == outer do return true
	return false
}

// The deepest view at a window point, the topmost layer first: the top page's dialogs (a modal
// one's scrim takes every point), the bar, the page. With `click`, a canvas that takes no pointer
// and no keys lets it through.
headless_hit :: proc(x, y: f64, click: bool) -> View {
	top := headless_top()
	if top == nil do return nil
	#reverse for d in g_dialogs {
		if d.page != top || d.hidden || d.card == nil do continue
		card := (^Tv)(d.card)
		r, _ := tv_layer(card)
		if t := tv_hit(card, r, x, y, click); t != nil do return View(t)
		if d.scrim != nil do return View(d.scrim)
	}
	if r, shown := tv_layer(g_headless.bar); shown {
		if t := tv_hit(g_headless.bar, r, x, y, click); t != nil do return View(t)
	}
	if top.native == nil do return nil
	page := (^Tv)(top.native)
	r, _ := tv_layer(page)
	return View(tv_hit(page, r, x, y, click))
}

tv_hit :: proc(t: ^Tv, r: Rect, x, y: f64, click: bool) -> ^Tv {
	if t.hidden || !auto_inside(x, y, {r.x, r.y, r.w, r.h}) do return nil
	#reverse for c in t.children {
		if hit := tv_hit(c, {r.x + c.rect.x, r.y + c.rect.y, c.rect.w, c.rect.h}, x, y, click); hit != nil do return hit
	}
	if click && t.kind == .Canvas {
		h := (^Canvas_State)(t.ptr)
		if canvas_passive(h.canvas) do return nil
	}
	return t
}

// Reads the lists' rows for what shows now: a row per item in view, from the list's offset.
headless_sync :: proc() {
	for t in g_headless.views do if t.kind == .List {
		h := (^List_State)(t.ptr)
		ih := h.list.item_height
		n := list_count(h)
		t.scroll = clamp(t.scroll, 0, max(0, f64(n) * ih - t.rect.h))
		first := int(t.scroll / ih)
		last := t.rect.h > 0 ? min(n, int((t.scroll + t.rect.h + ih - 1) / ih)) : first
		rows := max(0, last - first)
		for len(t.children) > rows {
			c := builtin.pop(&t.children)
			c.parent = nil
			tv_free(c)
		}
		for len(t.children) < rows do tv_heap(.Row, t)
		for c, i in t.children {
			c.index = first + i
			c.rect = {0, f64(c.index) * ih - t.scroll, t.rect.w, ih}
		}
	}
}

// The bar, list rows, the FAB and the tabs, in that order (headless_sync has read the rows).
headless_chrome :: proc(out: ^[dynamic]Auto_Element, allocator: runtime.Allocator) {
	clone :: proc(s: string, a: runtime.Allocator) -> string { return strings.clone(s, a) }
	rect :: proc(t: ^Tv) -> ([4]f64, bool) {
		r, _, shown := tv_rect(t)
		return {r.x, r.y, r.w, r.h}, shown
	}
	g := &g_headless
	if top := headless_top(); top != nil {
		if bar, bar_shown := rect(g.bar); bar_shown {
			append(out, Auto_Element{kind = .View, type = clone("AppBar", allocator), rect = bar, view = View(g.bar)})
			if top.page.title != "" {
				t := g.title
				append(out, Auto_Element{kind = .Label, text = clone(top.page.title, allocator), rect = {t.x, t.y, t.w, t.h}, view = View(g.bar)})
			}
			if r, shown := rect(g.back); shown do append(out, Auto_Element{kind = .Chrome, type = clone("IconButton", allocator), tooltip = clone("Back", allocator), rect = r, view = View(g.back)})
			if r, shown := rect(g.menu); shown do append(out, Auto_Element{kind = .Chrome, type = clone("IconButton", allocator), tooltip = clone("Menu", allocator), rect = r, view = View(g.menu)})
			for a in g.actions {
				r, shown := rect(a)
				if !shown do continue
				act := (^Action_Handle)(a.ptr).action
				e := Auto_Element{kind = .Chrome, type = clone(act.icon != .None ? "IconButton" : "TextButton", allocator), tooltip = clone(act.title, allocator), rect = r, view = View(a)}
				if act.icon == .None do e.text = clone(act.title, allocator)
				append(out, e)
			}
		}
	}
	for t in g.views {
		r, shown := rect(t)
		if !shown do continue
		#partial switch t.kind {
		case .List:
			h := (^List_State)(t.ptr)
			total := f64(h.count) * h.list.item_height
			append(out, Auto_Element{kind = .Scrollable, type = clone("ListView", allocator), rect = r, view = View(t),
				scroll = {vertical = true, before = t.scroll, after = max(0, total - t.scroll - t.rect.h)}})
			for row in t.children {
				rr, row_shown := rect(row)
				if !row_shown do continue
				it := list_item(h, row.index)
				append(out, Auto_Element{kind = .Region, type = clone("ListTile", allocator), rect = rr, view = View(row)})
				ih := it.subtitle == "" ? rr[3] : rr[3] / 2
				if it.title != "" do append(out, Auto_Element{kind = .Label, text = clone(it.title, allocator), rect = {rr[0], rr[1], rr[2], ih}, view = View(row)})
				if it.subtitle != "" do append(out, Auto_Element{kind = .Label, text = clone(it.subtitle, allocator), rect = {rr[0], rr[1] + ih, rr[2], rr[3] - ih}, view = View(row)})
			}
		case .Fab:
			fab := (^Fab_Handle)(t.ptr).fab
			append(out, Auto_Element{kind = .Button, type = clone("FloatingActionButton", allocator), text = clone(fab.title, allocator),
				tooltip = fmt.aprint(fab.icon, allocator = allocator), rect = r, view = View(t)})
		case .Tabbar:
			h := (^Tabbar_Handle)(t.ptr)
			for c in t.children {
				cr, tab_shown := rect(c)
				if !tab_shown do continue
				append(out, Auto_Element{kind = .Control, type = clone("Tab", allocator), text = clone(h.tabs[c.index].title, allocator),
					value = c.index == h.selected ? .On : .Off, rect = cr, view = View(c)})
			}
		}
	}
	if b := g.bubble; b.canvas != nil {
		if _, shown := rect(tv_of(b.canvas.root)); shown {
			append(out, Auto_Element{kind = .Label, type = clone("Tooltip", allocator), text = clone(b.text, allocator), rect = b.rect, view = b.canvas.root})
		}
	}
}

// The long press's bubble, kept for headless_chrome; the core hides it before its canvas goes.
headless_tip_bubble :: proc(h: ^Canvas_State, text: string, rect: [4]f64) {
	b := &g_headless.bubble
	headless_keep(&b.text, h != nil ? text : "")
	b.canvas = h
	if h == nil do return
	r, _ := headless_rect(h.root)
	centre := [2]f64{r[0] + rect[0] + rect[2] / 2, r[1] + rect[1] + rect[3] / 2}
	b.rect = tip_bubble_box(centre, tip_bubble_size({f64(len(text)) * 8, TIP_FONT_SIZE}), g_headless.size)
}

// A click on what the backends make themselves; a canvas with on_key and a Select also take the
// focus here (and then their own events, false).
headless_chrome_tap :: proc(v: View) -> bool {
	t := tv_of(v)
	if t == nil do return false
	#partial switch t.kind {
	case .Bar_Back:      nav_back_notify()
	case .Bar_Menu:      nav_menu_notify()
	case .Bar_Action:    action_notify((^Action_Handle)(t.ptr))
	case .Fab:           fab_notify((^Fab_Handle)(t.ptr))
	case .Tab:           tabbar_notify((^Tabbar_Handle)(t.parent.ptr), t.index)
	case .Dialog_Scrim:  dialog_scrim_notify(rawptr(t))
	case .Overlay_Scrim: overlay_scrim_notify((^Overlay_Handle)(t.ptr))
	case .Row:
		callback_enter()
		defer callback_exit()
		list_select((^List_State)(t.parent.ptr), t.index)
	case .Canvas:
		h := (^Canvas_State)(t.ptr)
		if h.canvas.on_key != nil && scope_live(h.scope) do g_headless.focus = v
		return false
	case .Select:
		g_headless.focus = v
		return false
	case:
		return false
	}
	return true
}

// ---- fingers (tester_press and the gestures made of it) ----

FINGERS     :: 5
FINGER_SLOP :: 8.0 // points a press may move and still tap

// A finger that is down. On a canvas it sends on_pointer (the first one) or pinches (a second one,
// as Android's ScaleGestureDetector); on a native list it scrolls it; elsewhere a release that
// stayed within FINGER_SLOP taps (automation_tap). A Scroll scrolls like a list; the first finger
// down is its primary press (scroll_press), which stays put while hdrag may still take it.
Finger :: struct {
	id:          int, // Tester_Gesture.id; 0: a free slot
	canvas:      ^Canvas_State, // nil: not on a canvas
	serial:      int,           // the canvas's (auto_registered)
	list:        ^Tv,           // a native list or a Scroll it scrolls
	pull:        bool,          // on a Scroll with on_refresh at its top: past FINGER_SLOP down, a pull
	pulling:     bool,          // reported to scroll_pull_notify
	pos, start:  [2]f64,        // window points
	moved:       f64,           // the farthest it went from start
	ignored:     bool,          // a second finger the canvas can't pinch with, a third, or a cancelled pinch's other
	pressed:     bool,          // on a Scroll: scroll_press follows it
	hdrag:       bool,          // and hdrag took it: its moves are the hdrag's
	swallowed:   bool,          // the Scroll's barrier took the press: no tap
	interrupted: bool,          // in a pinch: on_pointer hears nothing of it until the other finger lifts
}

// The pinch two fingers on one canvas make (one at a time).
Tester_Pinch :: struct {
	canvas:       ^Canvas_State,
	serial:       int,
	a, b:         int, // the fingers' ids; 0: none
	span, vspan:  f64, // at the Down
	angle, turn:  f64, // radians now, degrees since the Down
}

finger_of :: proc(id: int) -> ^Finger {
	if id <= 0 do return nil
	for &f in g_headless.fingers do if f.id == id do return &f
	return nil
}

// The finger's canvas, nil when it is not on one or the canvas went with its page.
finger_canvas :: proc(f: ^Finger) -> ^Canvas_State {
	if f.canvas == nil || !auto_registered(f.canvas, f.serial) do return nil
	return f.canvas
}

finger_local :: proc(h: ^Canvas_State, p: [2]f64) -> [2]f64 {
	return finger_view_local(h.root, p)
}

// Puts a finger down at a window point; 0 when every finger is down already.
finger_down :: proc(x, y: f64) -> int {
	f: ^Finger
	for &s in g_headless.fingers do if s.id == 0 {
		f = &s
		break
	}
	if f == nil do return 0
	g_headless.finger_seq += 1
	f^ = {id = g_headless.finger_seq, pos = {x, y}, start = {x, y}}
	hv := headless_hit(x, y, true)
	aw, ok := auto_widget_above(hv)
	if !ok || aw.kind != .Canvas {
		for t := tv_of(hv); t != nil; t = t.parent do if t.kind == .List || t.kind == .Scroll {
			f.list = t
			if t.kind == .Scroll {
				h := (^Scroll_State)(t.ptr)
				f.pull = h.scroll.on_refresh != nil && t.scroll == 0 && !g_headless.mouse // the mouse never pulls
				for o in g_headless.fingers do if o.id != f.id && o.list == t && o.pull do f.pull = false // the first finger's
				primary := h.scroll.barrier != nil || h.scroll.hdrag != nil // and, as on every platform, the touch's first finger
				for o in g_headless.fingers do if o.id != 0 && o.id != f.id do primary = false
				l := finger_view_local(View(t), {x, y})
				if primary do switch scroll_press(h, .Down, l.x, l.y) {
				case .Swallow: f.swallowed = true
				case .Watch:   f.pressed = true
				case .Pass, .Take, .Held:
				}
			}
			break
		}
		return f.id
	}
	h := (^Canvas_State)(aw.ptr)
	f.canvas, f.serial = h, aw.serial
	for &o in g_headless.fingers {
		if o.id == 0 || o.id == f.id || o.ignored || finger_canvas(&o) != h do continue
		if h.canvas.on_scale == nil || g_headless.pinch.a != 0 {
			f.ignored = true
			return f.id
		}
		d := f.pos - o.pos
		g_headless.pinch = {canvas = h, serial = f.serial, a = o.id, b = f.id, span = math.hypot(d.x, d.y), vspan = abs(d.y), angle = math.atan2(d.y, d.x)}
		o.interrupted, f.interrupted = true, true
		m := finger_local(h, (o.pos + f.pos) / 2)
		canvas_scale_notify(h, .Down, 1, 1, m.x, m.y)
		return f.id
	}
	headless_chrome_tap(h.root) // the keyboard focus, for a canvas with on_key
	l := finger_local(h, f.pos)
	canvas_pointer_notify(h, .Down, l.x, l.y, touch = !g_headless.mouse)
	return f.id
}

// Moves a finger to a window point. A pinch's finger only moves: finger_pinch reports it.
finger_move :: proc(f: ^Finger, to: [2]f64) {
	dy := to.y - f.pos.y
	f.pos = to
	f.moved = max(f.moved, math.hypot(to.x - f.start.x, to.y - f.start.y))
	if f.ignored || f.interrupted do return
	if h := finger_canvas(f); h != nil {
		l := finger_local(h, to)
		canvas_pointer_notify(h, .Move, l.x, l.y, touch = !g_headless.mouse)
	} else if f.list != nil && slice.contains(g_headless.views[:], f.list) {
		if f.list.kind == .Scroll {
			if f.pressed {
				l := finger_view_local(View(f.list), to)
				switch scroll_press((^Scroll_State)(f.list.ptr), .Move, l.x, l.y, scrolled = f.pulling) {
				case .Take:
					f.hdrag = true
					return
				case .Watch, .Held: // a platform's drag doesn't scroll within its slop either
					return
				case .Pass:
					f.pressed = false
					dy = to.y - f.start.y // the content catches up with the finger
				case .Swallow:
				}
			}
			if !f.pulling && to.y < f.start.y do f.pull = false // going up: a scroll, as on every backend
			headless_scroll_by(f.list, -dy) // the content follows the finger
			if f.pull && (f.pulling || to.y - f.start.y >= FINGER_SLOP) {
				f.pulling = true
				scroll_pull_notify((^Scroll_State)(f.list.ptr), .Move, to.y - f.start.y)
			}
		} else {
			f.list.scroll -= dy
			headless_sync()
		}
	}
}

// Whether the finger is one of the running pinch's.
finger_pinching :: proc(f: ^Finger) -> bool {
	p := &g_headless.pinch
	return p.a != 0 && (p.a == f.id || p.b == f.id)
}

// The pinch's Move (after its fingers moved) or Up (which ends it), as the fingers are now.
finger_pinch :: proc(kind: Pointer) {
	p := &g_headless.pinch
	if p.a == 0 do return
	a, b := finger_of(p.a), finger_of(p.b)
	h := p.canvas
	if a == nil || b == nil || !auto_registered(h, p.serial) {
		p^ = {}
		return
	}
	d := b.pos - a.pos
	angle := math.atan2(d.y, d.x)
	turn := angle - p.angle
	for turn > math.PI do turn -= 2 * math.PI
	for turn < -math.PI do turn += 2 * math.PI
	p.turn += turn * 180 / math.PI
	p.angle = angle
	span := math.hypot(d.x, d.y)
	scale := p.span > 0 ? span / p.span : 1
	vscale := p.vspan > 0 ? abs(d.y) / p.vspan : 1
	rotation := p.turn
	m := finger_local(h, (a.pos + b.pos) / 2)
	if kind != .Move do p^ = {}
	canvas_scale_notify(h, kind, scale, vscale, m.x, m.y, rotation = rotation)
}

// Lifts a finger (or the platform takes it: `cancel`).
finger_up :: proc(f: ^Finger, cancel: bool) {
	defer f^ = {}
	if finger_pinching(f) {
		p, h := g_headless.pinch, finger_canvas(f)
		finger_pinch(.Up) // as every backend ends it, a cancelled one too
		o := finger_of(p.a == f.id ? p.b : p.a)
		if o == nil do return
		if !cancel {
			o.interrupted = false // as on Android: the finger still down goes on to on_pointer
		} else if h != nil {
			// The platform took the gesture (Android's ACTION_CANCEL): on_pointer gets Cancel, the other finger nothing more.
			o.ignored = true
			l := finger_local(h, o.pos)
			canvas_pointer_notify(h, .Cancel, l.x, l.y, touch = !g_headless.mouse)
		}
		return
	}
	if f.ignored || f.interrupted do return
	if f.pressed && slice.contains(g_headless.views[:], f.list) {
		scroll_press((^Scroll_State)(f.list.ptr), cancel ? .Cancel : .Up, 0, 0)
		if f.hdrag do return
	}
	if f.pulling && slice.contains(g_headless.views[:], f.list) {
		scroll_pull_notify((^Scroll_State)(f.list.ptr), cancel ? .Cancel : .Up, f.pos.y - f.start.y)
		return
	}
	if f.swallowed do return // after the pull: a swallowed press still pulls
	if f.canvas != nil {
		h := finger_canvas(f)
		if h == nil do return
		l := finger_local(h, f.pos)
		canvas_pointer_notify(h, cancel ? .Cancel : .Up, l.x, l.y, touch = !g_headless.mouse)
	} else if !cancel && f.moved < FINGER_SLOP {
		automation_tap(f.pos.x, f.pos.y)
	}
}

// ---- the layout check ----

// What a user would see broken: a Row / Column whose flex-0 children and spacing need more than
// its main axis has (Flutter's RenderFlex overflow), or a label or a button with less than its
// natural size (single-line text, cut).
Tester_Overflow :: struct {
	node:    ^Node,
	message: string, // temp
}

OVERFLOW_SLACK :: 0.5 // points

// The top page's and its shown dialogs' overflows, as laid out now.
headless_overflows :: proc() -> [dynamic]Tester_Overflow {
	out := make([dynamic]Tester_Overflow, context.temp_allocator)
	top := headless_top()
	if top == nil || top.root == nil || top.size.x <= 0 || top.size.y <= 0 do return out
	overflow_walk(g_nodes[top.root], &out)
	for d in g_dialogs do if d.page == top && !d.hidden && d.body != nil do overflow_walk(g_nodes[d.body], &out)
	return out
}

overflow_walk :: proc(n: ^Node, out: ^[dynamic]Tester_Overflow) {
	if n == nil || n.hidden do return
	switch &k in n.kind {
	case Node_Leaf:
		t := tv_of(n.view)
		if t == nil || (t.kind != .Label && t.kind != .Button) do return
		need := node_natural(n)
		if k.wrap != nil do need = {n.rect.w, node_height_for(n, n.rect.w)} // breaks its lines at any width
		if need.x <= n.rect.w + OVERFLOW_SLACK && need.y <= n.rect.h + OVERFLOW_SLACK do return
		what := t.kind == .Label ? fmt.tprintf("label %q", (^Label_State)(t.ptr).label.text) : fmt.tprintf("button %q", (^Button_State)(t.ptr).button.title)
		append(out, Tester_Overflow{n, fmt.tprintf("the %s is cut: it needs %v × %v points and has %v × %v%s",
			what, need.x, need.y, n.rect.w, n.rect.h, headless_site(n.view))})
	case Node_Flex:
		main := int(k.axis)
		size := [2]f64{n.slot.w, n.slot.h}
		used: f64
		shown := 0
		for c in k.children { // as flex_place counts
			if c.node == nil || c.node.hidden do continue
			if shown > 0 do used += k.spacing
			shown += 1
			if c.flex <= 0 do used += k.axis == .Vertical ? node_height_for(c.node, n.slot.w) : node_natural(c.node)[main]
		}
		if used > size[main] + OVERFLOW_SLACK {
			name := k.axis == .Horizontal ? "Row" : "Column"
			append(out, Tester_Overflow{n, fmt.tprintf("a %s overflows by %v points: its children need %v and it has %v%s",
				name, used - size[main], used, size[main], headless_site(n.view))})
		}
		for c in k.children do overflow_walk(c.node, out)
	case Node_Box:
		overflow_walk(k.child, out)
	case Node_Overlay:
		overflow_walk(k.base, out)
		for l in k.layers do overflow_walk(l.node, out)
	case Node_Builder:
		overflow_walk(k.child, out)
	case Node_Scroll:
		overflow_walk(k.child, out)
	case Node_List:
		if !k.pin do for row in k.h.rows do overflow_walk(row.node, out)
	}
}

// Where the app made the Row / Column, label or button behind `v`, for the message.
headless_site :: proc(v: View) -> string {
	for sl in g_slots {
		if sl.ptr == nil do continue
		root: View
		switch sl.type {
		case Flex_State:   root = (^Flex_State)(sl.ptr).root
		case Label_State:  root = (^Label_State)(sl.ptr).root
		case Button_State: root = (^Button_State)(sl.ptr).root
		}
		if root != nil && root == v do return fmt.tprintf(" (made at %s(%d:%d))", sl.site.file_path, sl.site.line, sl.site.column)
	}
	return ""
}

// ---- time ----

// Queues `w` for `ms` from now on the fake clock; any thread.
headless_queue :: proc(w: Tester_Work, ms: int) {
	sync.mutex_lock(&g_headless.lock)
	defer sync.mutex_unlock(&g_headless.lock)
	w := w
	g_headless.seq += 1
	w.due, w.seq = g_headless.now + i64(max(ms, 0)), g_headless.seq
	append_auto(&g_headless.work, w)
}

// The first work due by `to`, in due then queue order, taken out of the queue.
headless_next :: proc(to: i64) -> (w: Tester_Work, ok: bool) {
	sync.mutex_lock(&g_headless.lock)
	defer sync.mutex_unlock(&g_headless.lock)
	best := -1
	for x, i in g_headless.work {
		if x.due > to do continue
		if best < 0 || x.due < g_headless.work[best].due || x.due == g_headless.work[best].due && x.seq < g_headless.work[best].seq do best = i
	}
	if best < 0 do return
	w = g_headless.work[best]
	ordered_remove(&g_headless.work, best)
	return w, true
}

// Moves the clock to `to`, running what comes due on the way, what that queues included.
headless_advance :: proc(to: i64) {
	for {
		w, ok := headless_next(to)
		if !ok do break
		g_headless.now = max(g_headless.now, w.due)
		switch {
		case w.timer != nil:
			timer_fire(w.timer)
		case w.fetch != nil:
			f := w.fetch
			status: int
			body: []u8
			if g_headless.http_request != nil {
				status, body = g_headless.http_request(g_headless.http_user, {method = f.method != "" ? f.method : "GET", url = f.url, headers = f.headers, body = f.body})
			} else if g_headless.http != nil {
				status, body = g_headless.http(g_headless.http_user, f.url)
			}
			f.status = status
			if body != nil do f.data = slice.clone(body, nv_heap())
			fetch_notify(f)
		case w.publish != nil:
			callback_enter()
			publish_notify(w.publish, .Failed, "")
			callback_exit()
		case w.retire != nil:
			scope_retire(w.retire) // unbracketed: destroyed now
		}
	}
	g_headless.now = max(g_headless.now, to)
}

// Downloads still waiting fail (status 0) while their pages are still up, so the app and an
// Image hear of them as of any failure.
headless_fail_fetches :: proc() {
	for {
		f: ^Fetch
		sync.mutex_lock(&g_headless.lock)
		for w, i in g_headless.work do if w.fetch != nil {
			f = w.fetch
			ordered_remove(&g_headless.work, i)
			break
		}
		sync.mutex_unlock(&g_headless.lock)
		if f == nil do return
		fetch_notify(f)
	}
}

// Whether a frame would do something: a shown canvas is dirty, or work is due now.
headless_busy :: proc() -> bool {
	for t in g_headless.views do if t.kind == .Canvas && t.dirty && tv_drawable(t) do return true
	sync.mutex_lock(&g_headless.lock)
	defer sync.mutex_unlock(&g_headless.lock)
	for w in g_headless.work do if w.due <= g_headless.now do return true
	return false
}

tv_drawable :: proc(t: ^Tv) -> bool {
	_, _, shown := tv_rect(t)
	return shown && t.rect.w > 0 && t.rect.h > 0
}

// One frame: every shown canvas that asked draws once, in creation order (one that asks again
// while drawing waits for the next frame).
headless_frame :: proc() {
	callback_enter()
	defer callback_exit()
	due := make([dynamic]^Tv, context.temp_allocator)
	for t in g_headless.views do if t.kind == .Canvas && t.dirty && tv_drawable(t) do append(&due, t)
	for t in due {
		if !slice.contains(g_headless.views[:], t) do continue // a draw before it took its page
		t.dirty = false
		canvas_draw_notify((^Canvas_State)(t.ptr), nil, t.rect.w, t.rect.h)
	}
}

// ---- resetting the core (the mock's tests and the tester) ----

// Every global back to zero (a test that crashed left them dirty, and its memory went with the
// runner's); the backends are the caller's.
core_reset :: proc() {
	g_nav, g_nav_pending, g_dialogs, g_dialogs_pending = {}, {}, {}, {}
	g_nav_building, g_callback_depth, g_cb_depth = 0, 0, 0
	g_nav_pop_waiting, g_nav_pop_root, g_nav_popping, g_nav_done_inside = nil, false, false, false
	g_lifecycle, g_quit, g_modifiers = {}, {}, {}
	g_main_ctx, g_main_thread = {}, 0
	g_scope_override, g_scopes_retired = nil, {}
	g_progress, g_scaffolds, g_canvas_lists = nil, nil, nil
	g_slots, g_slot_free = {}, 0
	g_nodes, g_layout_dirty = {}, false
	g_file_request = nil
	g_theme, g_dark, g_theme_live = {}, false, false
	g_keyboard_inset = 0
	g_clock = nil
	g_window = {}
	g_back, g_immersive = {}, false
	g_auto = {}
	g_tip, g_frames, g_cursor = {}, {}, {}
	g_menu = nil
	g_open_files = {}
}

// Tears down what is still up, bracketed: on_pop for every pushed page, on_close for every
// dialog, the root last; `root_pops` gives the root a pop of its own (its file dialog cancelled,
// on_pop), else it goes without, the way Android's relaunch reset does. Queued pages and dialogs
// go unbuilt.
core_teardown :: proc(root_pops: bool) {
	callback_enter()
	for len(g_nav) > 1 do nav_system_pop()
	if len(g_nav) == 1 {
		root := g_nav[0]
		if root_pops {
			tip_hide_all()
			dialog_close_page(root)
			file_detach_page(root)
			builtin.pop(&g_nav)
			if root.scope != nil do root.scope.detached = true
			g_backend.nav_release(root)
			root.root, root.native, root.scope = nil, nil, nil
			nav_detach_scaffold(root)
			if root.page.on_pop != nil {
				callback_enter()
				defer callback_exit()
				callback_in(root.slot, "on_pop")
				root.page.on_pop(root.page.user)
			}
		} else {
			dialog_close_page(root)
			scope_retire(root.scope)
			nav_detach_scaffold(root)
		}
		nav_actions_free(root)
		delete(root.page.title)
		slot_release(root.slot.index)
		free(root)
	}
	for h in g_nav_pending {
		scope_retire(h.scope)
		nav_actions_free(h)
		delete(h.page.title)
		slot_release(h.slot.index)
		free(h)
	}
	for len(g_dialogs_pending) > 0 do dialog_close(handle_of(g_dialogs_pending[0]))
	callback_exit()
}

// What is left once every scope died: the stacks' backing arrays (the test's allocator's) and the
// registries; the globals back to zero.
core_free :: proc() {
	delete(g_nodes)
	delete(g_nav)
	delete(g_nav_pending)
	delete(g_dialogs)
	delete(g_dialogs_pending)
	delete(g_scopes_retired)
	delete(g_app_id)
	delete(g_auto.widgets)
	delete(g_auto.tags)
	delete(g_tip.text)
	delete(g_slots)
	g_nodes = {}
	g_nav, g_nav_pending, g_dialogs, g_dialogs_pending, g_scopes_retired, g_app_id = {}, {}, {}, {}, {}, ""
	g_auto, g_tip, g_frames, g_cursor = {}, {}, {}, {}
	g_slots, g_slot_free = {}, 0
}

// Handles still in the table.
core_slots_used :: proc() -> (used: int) {
	for sl in g_slots do if sl.ptr != nil do used += 1
	return
}
