#+build js
#+private
package nv

// Web backend (HTML / CSS / JS, `-target:js_wasm32`): the DOM is the native toolkit. The wasm calls
// the "nv" import module of nv/web/nv.js, which creates, styles and appends elements and draws on
// <canvas>; nv/web/nv.css lays them out (Row / Column are flexboxes, an overlay a one-cell grid).
// A View is an element id in nv.js's table (never 0). Whoever creates an element releases it
// (web_create registers that with the current scope), which also takes it out of the document;
// parents only hold DOM children. Events come back through the exports at the bottom of this file
// (nv_web_*), which restore the Odin context and call the core's notifies. The rest is in the
// *_web.odin files (`#+build js`); nvbuild packages it (build/web: index.html, nv.js, nv.css, the
// compiler's odin.js, app.wasm and the assets) and serves it.

import "base:runtime"
import fmt "fmt"

foreign import nv_js "nv"

// An element id in nv.js's table; 0 is none.
@(private) Web_Id :: distinct u32

// The kinds nv.js reports through nv_web_event (EV in nv.js).
@(private) Web_Event :: enum i32 {
	Button, Input_Change, Input_Submit, Action, Back, Menu, Fab, Scrim, Tab, List_Select, Theme, Dialog_Scrim,
	Toggle, Select, Slider, Segment, Menu_Pick, Tap,
}

// The icon nv.js draws for the bar's back button, after the nv.Icon ones.
@(private) WEB_ICON_BACK :: len(Icon) // nv.js's ICONS: one path per Icon, then the back arrow

@(private, default_calling_convention = "contextless")
foreign nv_js {
	// Elements
	js_app            :: proc() -> Web_Id ---
	js_create         :: proc(tag, class: string) -> Web_Id ---
	js_release        :: proc(id: Web_Id) ---
	js_append         :: proc(parent, child: Web_Id) ---
	js_clear          :: proc(id: Web_Id) --- // takes the children out of the document, releasing none
	js_label          :: proc(class, link: string) -> Web_Id --- // a box around a span (an <a> with a link); js_text sets its
	js_text           :: proc(id: Web_Id, text: string) ---
	js_style          :: proc(id: Web_Id, property, value: string) ---
	js_attr           :: proc(id: Web_Id, name, value: string) ---
	js_class          :: proc(id: Web_Id, class: string, on: b32) ---
	js_hidden         :: proc(id: Web_Id, hidden: b32) ---
	js_inert          :: proc(id: Web_Id, inert: b32) ---
	js_disabled       :: proc(id: Web_Id, disabled: b32) --- // a form control's `disabled`
	js_focus          :: proc(id: Web_Id) ---
	js_input_focus    :: proc(id: Web_Id, select_all: b32) ---
	js_blur           :: proc(id: Web_Id) ---
	js_focused        :: proc(id: Web_Id) -> b32 --- // document.activeElement
	js_input_kind     :: proc(id: Web_Id, keyboard: Keyboard, secure: b32) ---
	js_icon           :: proc(id: Web_Id, icon: i32) ---
	js_listen         :: proc(id: Web_Id, kind: Web_Event, h: rawptr, arg: i32) ---
	js_scroll_pull    :: proc(id: Web_Id, h: rawptr) --- // a touch drag down from the top: nv_web_scroll_pull
	js_scroll_watch   :: proc(id: Web_Id, h: rawptr, flags: i32) --- // nv_web_scrolled; flags 1 hdrag, 2 hwheel, 4 barrier
	js_remove         :: proc(id: Web_Id) --- // out of the document, not released
	js_label_run      :: proc(label, run: Web_Id) --- // `run` before the label's text
	js_value          :: proc(id: Web_Id, buf: []u8) -> int --- // the value's length in bytes; copied if it fits
	js_set_value      :: proc(id: Web_Id, text: string) ---
	js_prop_set       :: proc(id: Web_Id, name: string, value: f64) --- // el[name] = value (checked, selectedIndex, ..)
	js_prop_get       :: proc(id: Web_Id, name: string) -> f64 ---
	js_option_add     :: proc(id: Web_Id, text: string) --- // an <option> in a <select>, else a segment button
	js_segment_select :: proc(id: Web_Id, index: i32) ---

	// The popup menu
	js_menu_create    :: proc(h: ^Menu_State) -> Web_Id ---
	js_menu_item      :: proc(menu: Web_Id, title: string, icon: i32, destructive, disabled, checked: b32) ---
	js_menu_open      :: proc(menu, anchor: Web_Id, x, y, w, h: f64) --- // at `anchor`'s (x, y, w, h)
	js_menu_close     :: proc(menu: Web_Id) --- // takes it down and releases it; no answer follows

	// The document
	js_title          :: proc(title: string) ---
	js_root_style     :: proc(property, value: string) ---
	js_color_scheme   :: proc(dark: b32) ---
	js_history        :: proc(depth: i32) ---
	js_show_page      :: proc() --- // a page below came back: draws its canvases

	// List and canvas
	js_list_create    :: proc(h: ^List_State, row_height: f64) -> Web_Id ---
	js_list_count     :: proc(id: Web_Id, count: i32) ---
	js_canvas_create  :: proc(h: ^Canvas_State, keys: b32) -> Web_Id ---
	js_canvas_focus   :: proc(id: Web_Id) ---
	js_tip_bubble_show :: proc(canvas: Web_Id, text: string, x, y, w, h: f64, fill, ink: u32) ---
	js_tip_bubble_hide :: proc() ---
	js_canvas_redraw  :: proc(id: Web_Id) ---
	js_semantics      :: proc() -> b32 --- // nv.start's `semantics`
	js_sem_sync       :: proc(canvas: Web_Id, items: rawptr, n: i32, text: rawptr) --- // n SEM_STRIDE f64 items into `text`
	js_place          :: proc(id: Web_Id, x, y, w, h: f64) ---
	js_measure        :: proc(id: Web_Id, out: ^[2]f64) --- // the natural (max-content) size
	js_measure_wrapped :: proc(id: Web_Id, width: f64) -> f64 --- // the height at that width
	js_observe_size   :: proc(id: Web_Id) --- // nv_web_resize on every change of its content box
	js_fill_rect      :: proc(x, y, w, h: f64, argb: u32) ---
	js_stroke_rect    :: proc(x, y, w, h: f64, argb: u32, width: f64) ---
	js_line           :: proc(x0, y0, x1, y1: f64, argb: u32, width: f64) ---
	js_fill_ellipse   :: proc(x, y, w, h: f64, argb: u32) ---
	js_stroke_ellipse :: proc(x, y, w, h: f64, argb: u32, width: f64) ---
	js_arc            :: proc(cx, cy, r, start, sweep: f64, argb: u32, width: f64) ---
	js_polyline       :: proc(points: rawptr, n: i32, argb: u32, width: f64) --- // n [2]f64 points
	js_lines          :: proc(segments: rawptr, n: i32, argb: u32, width: f64) --- // n [4]f64 segments
	js_fill_polygon   :: proc(points: rawptr, n: i32, argb: u32) --- // n [2]f64 points
	js_clip_push      :: proc(x, y, w, h: f64) ---
	js_clip_pop       :: proc() ---
	js_transform_push :: proc(cx, cy, angle, sx, sy: f64) ---
	js_draw_text      :: proc(text: string, x, y, size: f64, weight: i32, italic: b32, font: i32, argb: u32, spacing, line: f64) ---
	js_draw_text_rotated :: proc(text: string, x, y, angle, size: f64, weight: i32, italic: b32, font: i32, argb: u32, spacing, line: f64) ---
	js_measure_text   :: proc(text: string, size: f64, weight: i32, italic: b32, font: i32, spacing: f64) -> f64 ---
	js_text_height    :: proc(size: f64, weight: i32, italic: b32, font: i32) -> f64 ---
	js_draw_image     :: proc(bitmap: i32, x, y, w, h: f64, smooth: b32, alpha: f32) ---
	js_alpha_push     :: proc(alpha: f32) ---
	js_offscreen_begin :: proc(width, height: i32) -> b32 --- // the draw imports paint on a new canvas of that size
	js_offscreen_end  :: proc(out: rawptr) -> b32 --- // its pixels (straight alpha) to `out`, false if tainted; drawing goes back to the canvas it interrupted

	// Bitmaps, fonts, assets, downloads, timers
	js_bitmap         :: proc(data: []u8) -> i32 ---
	js_bitmap_release :: proc(bitmap: i32) ---
	js_bitmap_rgba    :: proc(width, height: i32, pixels: rawptr) -> i32 --- // 0 if the browser refused it
	js_bitmap_set_rgba :: proc(bitmap: i32, pixels: rawptr) ---
	js_image_set      :: proc(img: Web_Id, bitmap: i32, fit: i32) ---
	js_font           :: proc(data: []u8, weight: i32, italic: b32) -> i32 --- // 0 if the browser refused it
	js_font_release   :: proc(font: i32) ---
	js_asset_size     :: proc(path: string) -> int --- // -1 when missing
	js_asset_copy     :: proc(path: string, buf: []u8) ---
	js_fetch          :: proc(url: string, f: ^Fetch, timeout_ms: i32, method: string, headers: string, body: []u8, cookies: b32) ---
	js_fetch_image    :: proc(url: string, f: ^Fetch) ---
	js_open_url       :: proc(url: string) -> b32 ---
	js_url_path       :: proc(buf: []u8) -> int --- // location.pathname's length in bytes; copied if it fits
	js_url_set        :: proc(path: string, push: b32) ---
	js_url_back       :: proc() ---
	js_clipboard_set  :: proc(text: string) -> b32 ---
	js_timeout        :: proc(ms: i32, t: ^Timer) ---
	js_lock           :: proc(name: string, t: ^Timer) --- // fires `t` (nv_web_timer) once navigator.locks grants `name`
	js_unlock         :: proc(name: string) ---
	js_file_open      :: proc(r: ^File_Request, accept: string) ---
	js_file_save      :: proc(r: ^File_Request, name: string, data: []u8) ---

	// The theme
	js_system_dark    :: proc() -> b32 ---
	js_system_accent  :: proc() -> u32 --- // 0xAARRGGBB, 0 when the browser has none
}

@(private) g_web: struct {
	ctx:     runtime.Context,
	app:     Web_Id, // #nv-app in index.html: the bar over the pages; dialogs on top
	bar:     Web_Id,
	back:    Web_Id, // the bar's back button, shown on pushed pages
	menu:    Web_Id, // the bar's menu button, shown when nav_shows_menu
	title:   Web_Id,
	leading: Web_Id, // holds the top page's bar_leading
	trailing: Web_Id, // holds the top page's bar_trailing, before the action buttons
	actions: Web_Id, // holds the top page's action buttons
	buttons: [dynamic]Web_Id, // those buttons
	pages:   Web_Id, // one .nv-page per page on the stack
	size:    [2]f64, // the pages' content box (nv_web_resize)
	semantics: bool,  // the semantics mirror (semantics_web.odin)
	sem:     [dynamic]f64, // semantics_sync's items
	sem_bars: [dynamic]int, // and the record's barriers, by index
}

@(private)
web_view :: #force_inline proc "contextless" (id: Web_Id) -> View {
	return View(uintptr(id))
}

@(private)
web_id :: #force_inline proc "contextless" (v: View) -> Web_Id {
	return Web_Id(uintptr(v))
}

// An element that dies with the current scope.
@(private)
web_create :: proc(tag: string, class := "") -> Web_Id {
	id := js_create(tag, class)
	scope_on_dispose(web_release, rawptr(uintptr(id)))
	return id
}

@(private)
web_release :: proc(data: rawptr) {
	js_release(Web_Id(uintptr(data)))
}

@(private)
web_px :: proc(v: f64) -> string {
	return fmt.tprintf("%.2fpx", v)
}

// CSS's order: top, right, bottom, left.
@(private)
web_insets :: proc(i: Insets) -> string {
	return fmt.tprintf("%.2fpx %.2fpx %.2fpx %.2fpx", i.top, i.right, i.bottom, i.left)
}

@(private)
web_color :: proc(c: Color) -> string {
	a := color_argb(c)
	return fmt.tprintf("rgba(%d, %d, %d, %.3f)", a >> 16 & 0xff, a >> 8 & 0xff, a & 0xff, clamp(c.a, 0, 1))
}

@(private)
web_weight :: proc "contextless" (w: Weight) -> int {
	switch w {
	case .Default, .Regular: return 400
	case .Medium:            return 500
	case .Semibold:          return 600
	case .Bold:              return 700
	}
	return 400
}

// The CSS family of a loaded font (nv.js registers it as nv-font-<id>), the system font after it.
@(private)
web_font_family :: proc(f: ^Font) -> string {
	return fmt.tprintf("\"nv-font-%d\", var(--nv-font)", int(uintptr(f.native)))
}

// A Text_Style as inline CSS over the element's own (the class's) font; a zero field keeps it. A
// loaded face pins its own weight and slant, unless the style asks for others.
@(private)
web_style_text :: proc(id: Web_Id, s: Text_Style) {
	if s.size > 0 do js_style(id, "font-size", web_px(s.size))
	italic := s.italic
	if f := s.font; f != nil {
		js_style(id, "font-family", web_font_family(f))
		if s.weight == .Default do js_style(id, "font-weight", fmt.tprint(f.weight))
		italic ||= f.italic
	}
	if s.weight != .Default do js_style(id, "font-weight", fmt.tprint(web_weight(s.weight)))
	if italic do js_style(id, "font-style", "italic")
	if s.color.a > 0 do js_style(id, "color", web_color(s.color))
}

// ---- entry points from nv.js ----

// Clicks, edits and the like. The whole call is one callback (nv.js runs it from a DOM event).
@(private, export)
nv_web_event :: proc "c" (kind: Web_Event, h: rawptr, arg: i32) {
	context = g_web.ctx
	callback_enter()
	defer callback_exit()
	switch kind {
	case .Button:
		b := (^Button_State)(h)
		context = b.ctx
		button_notify(b)
	case .Input_Change:
		i := (^Input_State)(h)
		context = i.ctx
		input_notify(i, i.input.on_change)
	case .Input_Submit:
		i := (^Input_State)(h)
		context = i.ctx
		input_notify(i, i.input.on_submit)
	case .Action:
		a := (^Action_Handle)(h)
		context = a.ctx
		action_notify(a)
	case .Back:
		nav_back_notify()
	case .Menu:
		nav_menu_notify()
	case .Fab:
		f := (^Fab_Handle)(h)
		context = f.ctx
		fab_notify(f)
	case .Scrim:
		o := (^Overlay_Handle)(h)
		context = o.ctx
		overlay_scrim_notify(o)
	case .Tab:
		t := (^Tabbar_Handle)(h)
		context = t.ctx
		web_tab_clicked(t, int(arg))
	case .List_Select:
		l := (^List_State)(h)
		context = l.ctx
		if l.list.on_select != nil do list_select(l, int(arg))
	case .Theme:
		if g_theme.mode == .System {
			_theme_apply_mode()
			theme_notify()
		}
	case .Dialog_Scrim:
		dialog_scrim_notify(h) // `h` is the scrim's id
	case .Toggle:
		t := (^Toggle_State)(h)
		context = t.ctx
		web_toggle_changed(t, arg != 0)
	case .Tap:
		c := (^Container_State)(h)
		context = c.ctx
		container_tap_notify(c)
	case .Select:
		s := (^Select_State)(h)
		context = s.ctx
		select_pick_notify(s, int(arg)) // a <select>'s change: no event for the current option
	case .Slider:
		s := (^Slider_State)(h)
		context = s.ctx
		web_slider_moved(s, arg != 0)
	case .Segment:
		s := (^Segmented_State)(h)
		context = s.ctx
		web_segment_clicked(s, int(arg))
	case .Menu_Pick:
		m := (^Menu_State)(h)
		context = m.ctx
		web_menu_picked(m, int(arg))
	}
}

// A Scroll's pull (js_scroll_pull): kind 1 move, 2 up, 3 cancel; dy CSS pixels below where it began.
@(private, export)
nv_web_scroll_pull :: proc "c" (h: ^Scroll_State, kind: i32, dy: f64) {
	context = g_web.ctx
	scroll_pull_notify(h, kind == 1 ? .Move : kind == 2 ? .Up : .Cancel, dy)
}

// A Scroll's offset moved (js_scroll_watch).
@(private, export)
nv_web_scrolled :: proc "c" (h: ^Scroll_State) {
	context = g_web.ctx
	scroll_scrolled(h)
}

// The primary press on a Scroll with barrier or hdrag (CSS pixels in its box), kind in Pointer's
// order; the verdict is Press_Verdict's.
@(private, export)
nv_web_scroll_press :: proc "c" (h: ^Scroll_State, kind: i32, x, y: f64) -> i32 {
	context = g_web.ctx
	return i32(scroll_press(h, Pointer(clamp(kind, 0, 3)), x, y))
}

@(private, export)
nv_web_scroll_hwheel :: proc "c" (h: ^Scroll_State, x, y, dx: f64) -> b32 {
	context = g_web.ctx
	return b32(scroll_hwheel_notify(h, x, y, dx))
}

// A list row came into view; `fresh` when nv.js made its elements just now.
@(private, export)
nv_web_list_bind :: proc "c" (h: ^List_State, index: i32, title, subtitle: Web_Id, fresh: b32) {
	context = h.ctx
	callback_enter()
	defer callback_exit()
	if fresh {
		h.cells_created += 1
		web_style_text(title, h.list.title_style)
		web_style_text(subtitle, h.list.subtitle_style)
	}
	item := list_item(h, int(index))
	js_text(title, item.title)
	js_text(subtitle, item.subtitle)
}

@(private, export)
nv_web_draw :: proc "c" (h: ^Canvas_State, width, height: f64) {
	context = h.ctx
	canvas_draw_notify(h, nil, width, height)
	if g_web.semantics do semantics_sync(h)
}

// The page host's size changed: every page has that size, the top one is laid out again.
@(private, export)
nv_web_resize :: proc "c" (width, height: f64) {
	context = g_web.ctx
	g_web.size = {width, height}
	if len(g_nav) == 0 do return
	for e in g_nav[:len(g_nav) - 1] do e.size = g_web.size // laid out when on top again
	nav_layout_notify(g_nav[len(g_nav) - 1], width, height)
}

web_url_path :: proc(allocator := context.allocator) -> string {
	buf := make([]u8, js_url_path(nil), allocator)
	js_url_path(buf)
	return string(buf)
}

// Back or Forward between the app's entries (url_set) of the page on top; false when a modal
// dialog or an open drawer took it, as nav_back_notify, so nv.js undoes it.
@(private, export)
nv_web_url :: proc "c" () -> b32 {
	context = g_web.ctx
	if dialog_top_modal() != nil do return false
	callback_enter()
	defer callback_exit()
	if s := scaffold_top_drawer(); s != nil {
		scaffold_close_drawer(handle_of(s))
		return false
	}
	if g_url.handler == nil do return true
	callback_in_other("url handler", "")
	g_url.handler(g_url.user, url_path(context.temp_allocator))
	return true
}

// A font loaded: text measures again.
@(private, export)
nv_web_fonts :: proc "c" () {
	if len(g_nav) == 0 do return // before run: nothing measured yet
	context = g_web.ctx
	callback_enter()
	defer callback_exit()
	node_remeasure_all()
}

@(private, export)
nv_web_pointer :: proc "c" (h: ^Canvas_State, kind: i32, x, y: f64, mods: i32, touch: b32) {
	context = h.ctx
	if kind < 0 || kind > i32(max(Pointer)) do return
	canvas_pointer_notify(h, Pointer(kind), x, y, transmute(Modifiers)u8(mods), bool(touch))
}

// A mouse over the canvas with no button down, or (inside 0) gone from it.
@(private, export)
nv_web_hover :: proc "c" (h: ^Canvas_State, x, y: f64, inside: b32) {
	context = h.ctx
	canvas_hover_notify(h, x, y, bool(inside))
}

// A mouse over the canvas, a button held or not, or (inside 0) gone from it: the cursor.
@(private, export)
nv_web_cursor :: proc "c" (h: ^Canvas_State, x, y: f64, inside: b32) {
	context = h.ctx
	canvas_cursor_notify(h, x, y, bool(inside))
}

// A wheel event in points at (x, y); false without on_scroll, so the page scrolls instead.
@(private, export)
nv_web_scroll :: proc "c" (h: ^Canvas_State, dx, dy, x, y: f64, pixels, mods: i32) -> b32 {
	context = h.ctx
	if h.canvas.on_scroll == nil do return false
	canvas_scroll_notify(h, dx, dy, {x, y, true, pixels != 0}, transmute(Modifiers)u8(mods))
	return true
}

// A key (Key's value) while the canvas has the focus; true when on_key took it (prevented).
@(private, export)
nv_web_key :: proc "c" (h: ^Canvas_State, key: i32, down: b32, mods: i32) -> b32 {
	context = h.ctx
	if key < 0 || key > i32(max(Key)) do return false
	return b32(canvas_key_notify(h, Key(key), bool(down), transmute(Modifiers)u8(mods)))
}

// The canvas lost the focus.
@(private, export)
nv_web_key_blur :: proc "c" (h: ^Canvas_State) {
	context = h.ctx
	canvas_key_blur(h)
}

// Two touches' pinch: kind 0 begin, 1 change, 2 end; the turn in degrees since the begin.
@(private, export)
nv_web_scale :: proc "c" (h: ^Canvas_State, kind: i32, scale, vscale, fx, fy: f64, mods: i32, rotation: f64) {
	context = h.ctx
	canvas_scale_notify(h, Pointer(kind), scale, vscale, fx, fy, transmute(Modifiers)u8(mods), rotation)
}

// A buffer for bytes nv.js hands over (a download), on the heap like Fetch.data.
@(private, export)
nv_web_alloc :: proc "c" (n: i32) -> rawptr {
	context = g_web.ctx
	return raw_data(make([]u8, int(max(n, 0)), nv_heap()))
}

// A download finished: the status (0 without a response) and `n` bytes at `data` (from
// nv_web_alloc), or n < 0 without any.
@(private, export)
nv_web_fetched :: proc "c" (f: ^Fetch, status: i32, data: rawptr, n: i32) {
	context = f.ctx
	f.status = int(status)
	if n >= 0 do f.data = ([^]u8)(data)[:n]
	fetch_notify(f)
}

// bitmap_fetch's <img> loaded (id > 0, its size) or failed (0).
@(private, export)
nv_web_image :: proc "c" (f: ^Fetch, id, w, h: i32) {
	context = f.ctx
	b: ^Bitmap
	if id > 0 {
		b = new(Bitmap)
		b^ = {width = int(w), height = int(h), refs = 1, native = rawptr(uintptr(id))}
	}
	fetch_notify_bitmap(f, b)
}

// A file dialog ended: the name and the bytes (open) are from nv_web_alloc, taken over here.
@(private, export)
nv_web_file :: proc "c" (r: ^File_Request, status: i32, name: rawptr, name_n: i32, data: rawptr, data_n: i32) {
	context = r.ctx
	n := string(([^]u8)(name)[:max(name_n, 0)])
	ok := File_Status(status) == .Ok
	if ok && !r.save {
		file_set_result(r, n, ([^]u8)(data)[:max(data_n, 0)])
	} else {
		if ok do file_set_result(r, n)
		if data != nil do free(data, nv_heap())
	}
	if name != nil do free(name, nv_heap())
	file_notify(r, File_Status(status))
}

@(private, export)
nv_web_timer :: proc "c" (t: ^Timer) {
	timer_fire(t)
}

// The navigation depth, which nv.js keeps the browser history in step with.
@(private, export)
nv_web_depth :: proc "c" () -> i32 {
	return i32(len(g_nav) - 1)
}
