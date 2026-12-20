#+build-project-name nv
#+build !js
package nv

// The mock backend and the fixture of the core's tests (`odin run tools/nvbuild -- test`). The
// `#+build-project-name nv` tag keeps the *_test.odin files in `odin check nv` and `odin test nv`
// and out of every app build (whose project is `app`), so no app links core:testing.
//
// The mock logs every backend call that does something ("nav_push Home", "label_set_text hi",
// "bitmap_decode refused", ..; expect_log compares); the pure queries (input_text and the theme's
// system dark / accent) only answer. It makes fake views: a Mock_View in the current scope that a
// disposer releases, the way a backend's own reference is (objc_own, android_own_ref), so
// mock.views counts the views whose scope is still alive. It checks the state each call expects
// from the core and answers from settable fields. `retire` picks when a popped page's or a closed
// dialog's scope is retired: inside _nav_release / _dialog_close (.Now: macOS, Android, iOS
// dialogs and back / swipe pops, GTK pages with no slide running) or at mock_retire_parked (.Later:
// GTK pages after a slide and GTK dialogs from an idle, Windows after DestroyWindow, iOS pages
// popped by pop()).
//
// A test plays the platform: what a native callback runs sits between callback_enter and
// callback_exit (or goes through button_notify, action_notify, nav_back_notify), and its temp
// memory dies at the outermost callback_exit, as the app's does. The core is package globals, so
// the tests run on one thread. What the core allocates with context.allocator (page, action and
// dialog handles, titles, bitmaps, fonts, the stacks' backing arrays) goes through the runner's
// per-test tracking allocator, which fails a test that leaks it (ODIN_TEST_FAIL_ON_BAD_MEMORY).
// The heap (label texts, button titles, Scope, Fetch) and the scopes' arenas are not tracked:
// mock.views catches a scope that never died.

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:slice"
import "core:strings"
import "core:testing"

when ODIN_TEST {
	#assert(#config(ODIN_TEST_THREADS, 0) == 1, "nv's tests share the core's globals: run them with -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true (nvbuild test does)")
	#assert(#config(ODIN_TEST_FAIL_ON_BAD_MEMORY, false), "nv's tests check for leaks: run them with -define:ODIN_TEST_THREADS=1 -define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true (nvbuild test does)")
}

Mock_Retire :: enum { Now, Later }

mock: struct {
	t:                 ^testing.T,
	arena:             virtual.Arena,   // the log and the views' texts: outlive every scope
	log:               [dynamic]string,
	views:             int,             // Mock_Views whose scope is alive
	retire:            Mock_Retire,
	parked:            [dynamic]^Scope, // .Later: until mock_retire_parked
	fetches:           [dynamic]^Fetch, // in fetch_start order, nil once finished
	files:             [dynamic]^File_Request, // in file_open / file_save order, nil once finished
	publishes:         [dynamic]^Publish_Request, // in file_publish order, nil once finished
	publish_copy:      bool,            // file_publish copies like the desktops (file_publish_copy) instead
	nav_pop_ok:        bool,            // false: the platform refuses (UIKit mid-transition)
	nav_pop_reenters:  bool,            // _nav_pop reports a transition done from inside (UIKit ending a swipe)
	decode_ok:         bool,
	font_ok:           bool,
	asset:             []u8,            // what _asset_read returns, whatever the path
	system_dark:       bool,
	system_accent:     Color,
	modal_after_close: ^Dialog_State,  // dialog_top_modal() as _dialog_close saw it
	timers:            [dynamic]^Timer, // in post_delayed order, until mock_fire_timers
	overlaid:          [dynamic][2]View, // (overlay, child) per _overlay_place add
	menu:              ^Menu_State,     // the shown menu, until menu_notify or _menu_close
	scroll_bar:        f64,             // _scroll_bar_width's answer (a classic bar's width)
}

mock_backend := Backend{
	run                 = mock_run,
	nav_push            = mock_nav_push,
	nav_pop             = mock_nav_pop,
	nav_release         = mock_nav_release,
	nav_chrome_changed  = mock_nav_chrome_changed,
	list_init           = mock_list_init,
	list_reload         = mock_list_reload,
	flex_create         = mock_flex_create,
	container_init      = mock_container_init,
	container_update    = mock_container_update,
	layout_init         = mock_layout_init,
	scroll_init         = mock_scroll_init,
	scroll_update       = mock_scroll_update,
	scroll_set_child    = mock_scroll_set_child,
	scroll_offset       = proc(h: ^Scroll_State) -> f64 { return h.offset }, // the platform is where the core put it
	scroll_bar_width    = proc() -> f64 { return mock.scroll_bar },
	label_init          = mock_label_init,
	label_update        = mock_label_update,
	label_measure_wrapped = mock_label_measure_wrapped,
	input_init          = mock_input_init,
	input_text          = mock_input_text,
	input_set_text      = mock_input_set_text,
	input_focus         = mock_input_focus,
	input_unfocus       = mock_input_unfocus,
	input_focused       = proc(h: ^Input_State) -> bool { return false }, // the mock keeps no focus
	button_init         = mock_button_init,
	button_update       = mock_button_update,
	toggle_init         = mock_toggle_init,
	toggle_update       = mock_toggle_update,
	select_init         = mock_select_init,
	select_update       = mock_select_update,
	slider_init         = mock_slider_init,
	slider_update       = mock_slider_update,
	segmented_init      = mock_segmented_init,
	segmented_update    = mock_segmented_update,
	menu_show           = mock_menu_show,
	menu_close          = mock_menu_close,
	canvas_init         = mock_canvas_init,
	canvas_redraw       = mock_canvas_redraw,
	canvas_focus        = mock_canvas_focus,
	canvas_tooltip      = mock_canvas_tooltip,
	canvas_cursor       = mock_canvas_cursor,
	tip_bubble          = mock_tip_bubble,
	view_set_tooltip    = mock_view_set_tooltip,
	render_offscreen    = mock_render_offscreen,
	image_init          = mock_image_init,
	image_set_bitmap    = mock_image_set_bitmap,
	holder_create       = proc() -> View { return mock_view("holder") },
	holder_add          = proc(holder, child: View) { mock_log("holder_add %s", mock_view_name(child)) },
	holder_remove       = proc(holder, child: View, scope: ^Scope) {
		mock_log("holder_remove %s", mock_view_name(child))
		scope_retire(scope)
	},
	bitmap_decode       = mock_bitmap_decode,
	bitmap_free         = mock_bitmap_free,
	bitmap_scale        = proc(b: ^Bitmap, w, h: int) -> bool {
		mock_log("bitmap_scale %dx%d to %dx%d", b.width, b.height, w, h)
		return true
	},
	bitmap_rgba         = mock_bitmap_rgba,
	font_load           = mock_font_load,
	font_free           = mock_font_free,
	text_size           = headless_text_size,
	asset_read          = mock_asset_read,
	fetch_start         = mock_fetch_start,
	open_url            = mock_open_url,
	open_settings       = mock_open_settings,
	clipboard_set       = mock_clipboard_set,
	quit                = mock_quit,
	immersive_changed   = mock_immersive_changed,
	file_request        = mock_file_request,
	file_publish        = mock_file_publish,
	dialog_show         = mock_dialog_show,
	dialog_close        = mock_dialog_close,
	dialog_set_hidden   = mock_dialog_set_hidden,
	view_set_hidden     = mock_view_set_hidden,
	core_layout         = true,
	view_place          = mock_view_place,
	view_measure        = mock_view_measure,
	view_set_enabled    = mock_view_set_enabled,
	overlay_init        = mock_overlay_init,
	overlay_place       = mock_overlay_place,
	overlay_scrim_init  = mock_overlay_scrim_init,
	fab_init            = mock_fab_init,
	tabbar_init         = mock_tabbar_init,
	tabbar_select       = mock_tabbar_select,
	post_delayed        = mock_post_delayed,
	post_timer          = mock_post_timer,
	theme_system_dark   = mock_theme_system_dark,
	theme_system_accent = mock_theme_system_accent,
	theme_apply_mode    = mock_theme_apply_mode,
	theme_recolor       = mock_theme_recolor,
}

// A test that forgets mock_begin still never reaches the platform.
@(init)
mock_install :: proc "contextless" () {
	g_backend = mock_backend
	g_draw_mock = mock_log
}

// Starts a test on a clean core: every global back to zero (a test that crashed left them dirty,
// and its memory went with the runner's), and the mock installed with its default answers.
mock_begin :: proc(t: ^testing.T) {
	core_reset()
	g_backend = mock_backend
	g_draw_mock = mock_log
	mock = {t = t, nav_pop_ok = true, decode_ok = true, font_ok = true}
	if virtual.arena_init_growing(&mock.arena) != nil do testing.fail_now(t, "no arena for the mock")
	mock.log = make([dynamic]string, mock_allocator())
	mock.parked = make([dynamic]^Scope, mock_allocator())
	mock.fetches = make([dynamic]^Fetch, mock_allocator())
	mock.files = make([dynamic]^File_Request, mock_allocator())
	mock.publishes = make([dynamic]^Publish_Request, mock_allocator())
	mock.timers = make([dynamic]^Timer, mock_allocator())
	mock.overlaid = make([dynamic][2]View, mock_allocator())
}

// Ends a test, then fails on what it left. What is still up is torn down the way Android's relaunch
// reset does in jni_on_create (on_pop for every pushed page, on_close for every dialog), then the
// root is freed without its on_pop, so every scope dies; downloads in flight fail, open file dialogs end cancelled and publishes are freed unanswered. A real app exit
// runs none of this. Then no view and no open callback bracket may be left. Nothing may still be pending: every outermost build is followed by a flush, so a
// page or dialog left queued is a core bug (it is still torn down, so the report stays short).
// The stacks' backing arrays are freed, since they hold this test's allocator.
mock_end :: proc(t: ^testing.T, loc := #caller_location) {
	testing.expect(t, g_callback_depth == 0 && g_nav_building == 0 && g_scope_override == nil, "a callback bracket was left open", loc = loc)
	testing.expectf(t, len(g_nav_pending) == 0 && len(g_dialogs_pending) == 0, "%d pages and %d dialogs were left pending",
		len(g_nav_pending), len(g_dialogs_pending), loc = loc)
	core_teardown(root_pops = false)
	mock_retire_parked()
	for f, i in mock.fetches do if f != nil do mock_fetch_finish(i, nil)
	for f, i in mock.files do if f != nil do mock_file_finish(i, .Cancelled)
	for p, i in mock.publishes {
		if p == nil do continue
		p.on_done = nil // the test's own defers have run: its user data may be gone
		mock_publish_finish(i, .Failed)
	}
	mock_fire_timers() // the cancelled ones only free themselves
	testing.expectf(t, len(g_nodes) == 0, "%d layout nodes outlived their scopes", len(g_nodes), loc = loc)
	testing.expectf(t, g_progress == nil, "a progress outlived its scope", loc = loc)
	testing.expectf(t, g_canvas_lists == nil, "a canvas list outlived its scope", loc = loc)
	testing.expectf(t, g_scaffolds == nil, "a scaffold outlived its scope", loc = loc)
	testing.expectf(t, mock.views == 0, "%d views outlived their page or dialog", mock.views, loc = loc)
	used := core_slots_used()
	testing.expectf(t, used == 0, "%d handles outlived their page or dialog", used, loc = loc)
	core_free()
	virtual.arena_destroy(&mock.arena)
}

mock_allocator :: proc() -> runtime.Allocator {
	return virtual.arena_allocator(&mock.arena)
}

mock_log :: proc(format: string, args: ..any) {
	append(&mock.log, fmt.aprintf(format, ..args, allocator = mock_allocator()))
}

mock_log_clear :: proc() {
	clear(&mock.log)
}

// Fails unless the calls logged since the last check are exactly `want`, in order; starts a new log.
expect_log :: proc(t: ^testing.T, want: ..string, loc := #caller_location) {
	if !slice.equal(mock.log[:], want) {
		testing.expectf(t, false, "calls:\n\t%s\nwant:\n\t%s", strings.join(mock.log[:], "\n\t", context.temp_allocator),
			strings.join(want, "\n\t", context.temp_allocator), loc = loc)
	}
	clear(&mock.log)
}

// A precondition the core owes the backend; a broken one fails the running test.
mock_require :: proc(ok: bool, what: string, loc := #caller_location) {
	testing.expect(mock.t, ok, what, loc = loc)
}

// A fake native view in the current scope, released by a disposer like a backend's reference.
Mock_View :: struct {
	kind:   string,
	text:   string, // what the widget shows (mock arena)
	hidden: bool,
	box:    ^Container_State, // a container's
	style:  Text_Style,       // a label's
}

mock_view :: proc(kind: string, text := "") -> View {
	v := scope_new_in(Mock_View)
	v^ = {kind = kind, text = strings.clone(text, mock_allocator())}
	scope_on_dispose(mock_view_release, v)
	mock.views += 1
	return View(rawptr(v))
}

mock_view_of :: proc(v: View) -> ^Mock_View {
	return (^Mock_View)(rawptr(v))
}

mock_view_release :: proc(data: rawptr) {
	v := (^Mock_View)(data)
	mock.views -= 1
	if v.text == "" do mock_log("release %s", v.kind)
	else do mock_log("release %s %s", v.kind, v.text)
}

mock_retire :: proc(s: ^Scope) {
	switch mock.retire {
	case .Now:   scope_retire(s)
	case .Later: append(&mock.parked, s)
	}
}

// The platform's later event: unbracketed like a GTK idle or WM_NV_DESTROY, or `bracketed` like
// iOS's didMoveToParentViewController:, whose callback_exit then destroys them.
mock_retire_parked :: proc(bracketed := false) {
	if bracketed do callback_enter()
	for s in mock.parked do scope_retire(s)
	clear(&mock.parked)
	if bracketed do callback_exit()
}

// Every timer posted so far is up, in post order (a timer posted meanwhile waits for the next call).
mock_fire_timers :: proc() {
	timers := mock.timers[:]
	mock.timers = make([dynamic]^Timer, mock_allocator())
	for t in timers do timer_fire(t)
}

mock_view_name :: proc(v: View) -> string {
	m := mock_view_of(v)
	return m.text == "" ? m.kind : fmt.tprintf("%s %s", m.kind, m.text)
}

// The user typed `text` (and pressed Enter, with submit), reported the way the backends do.
mock_type :: proc(h: ^Input_State, text: string, submit := false) {
	mock_view_of(h.root).text = strings.clone(text, mock_allocator())
	input_notify(h, submit ? h.input.on_submit : h.input.on_change)
}

// Download `i` (fetch_start order) finished with `data` (nil = failed) and `status` (-1: 200 with
// data, 0 without), posted back like _post_main / dispatch_async_f / nativeOnFetch.
mock_fetch_finish :: proc(i: int, data: []u8, status := -1) {
	f := mock.fetches[i]
	mock.fetches[i] = nil
	f.data = slice.clone(data, nv_heap()) // fetch_notify frees it with nv_heap
	f.status = status >= 0 ? status : (data != nil ? 200 : 0)
	fetch_notify(f)
}

// File dialog `i` (file_open / file_save order) ended, reported like a panel's completion.
mock_file_finish :: proc(i: int, status: File_Status, name := "", data: []u8 = nil) {
	r := mock.files[i]
	mock.files[i] = nil
	if status == .Ok do file_set_result(r, name, slice.clone(data, nv_heap()))
	file_notify(r, status)
}

// Answers file_publish number `i` as a backend does: on the main thread, in a callback bracket.
mock_publish_finish :: proc(i: int, status: File_Status, name := "") {
	r := mock.publishes[i]
	mock.publishes[i] = nil
	callback_enter()
	defer callback_exit()
	publish_notify(r, status, name)
}

// ---- the backend ----

// GTK's on_activate: the platform is up, so the theme starts and the root page is built.
mock_run :: proc() {
	callback_enter()
	defer callback_exit()
	theme_start()
	nav_show_root()
}

mock_nav_push :: proc(e: ^Page_State) {
	mock_require(e == g_nav[len(g_nav) - 1] && e.root != nil, "_nav_push shows the built top page")
	mock_log("nav_push %s", e.page.title)
}

mock_nav_pop :: proc(top, below: ^Page_State) -> bool {
	mock_require(below == g_nav[len(g_nav) - 1] && !slice.contains(g_nav[:], top), "_nav_pop: `top` already left g_nav")
	mock_log("nav_pop %s -> %s", top.page.title, below.page.title)
	if mock.nav_pop_reenters do nav_transition_done()
	return mock.nav_pop_ok
}

mock_nav_release :: proc(e: ^Page_State) {
	mock_require(e.root != nil && !slice.contains(g_nav[:], e), "_nav_release gets a shown page that left g_nav")
	mock_log("nav_release %s", e.page.title)
	mock_retire(e.scope)
}

// One line per part, in Chrome_Part order. Menu also comes for a page whose `build` runs.
mock_nav_chrome_changed :: proc(e: ^Page_State, parts: Chrome_Parts) {
	mock_require(parts != {}, "_nav_chrome_changed gets a part")
	mock_require(e.root != nil || parts == {.Menu}, "_nav_chrome_changed gets a shown page")
	for part in parts do switch part {
	case .Title:      mock_log("nav_title_changed %s", e.page.title)
	case .Actions:    mock_log("nav_actions_changed %d", len(e.actions))
	case .Leading:    mock_log("nav_leading_changed %s %s", e.page.title, e.bar_leading == nil ? "none" : mock_view_name(e.bar_leading))
	case .Trailing:   mock_log("nav_trailing_changed %s %s", e.page.title, e.bar_trailing == nil ? "none" : mock_view_name(e.bar_trailing))
	case .Bar_Hidden: mock_log("nav_bar_hidden_changed %s %v", e.page.title, e.bar_hidden)
	case .Menu:       mock_log("nav_menu_changed %s %v", e.page.title, nav_shows_menu(e))
	}
}

mock_immersive_changed :: proc() {
	mock_log("immersive_changed %v", g_immersive)
}

// Logged by the public proc's name.
mock_file_request :: proc(r: ^File_Request) {
	mock_require(r.page != nil, "_file_request gets an attached request")
	mock_require(!(r.folder && r.save), "_file_request: a folder is not a save")
	append(&mock.files, r)
	switch {
	case r.folder: mock_log("folder_open %s", r.title)
	case r.save:   mock_log("file_save %s %d", r.name, len(r.data))
	case:          mock_log("file_open %s", strings.join(r.extensions, ",", context.temp_allocator))
	}
}

mock_file_publish :: proc(r: ^Publish_Request) {
	mock_log("file_publish %s from %s", r.target, r.from_path)
	if mock.publish_copy {
		file_publish_copy(r)
		return
	}
	append(&mock.publishes, r)
}

mock_list_init :: proc(h: ^List_State) {
	h.root = mock_view("list")
	mock_log("list_init")
}

mock_list_reload :: proc(h: ^List_State) {
	mock_log("list_reload")
}

mock_flex_create :: proc(f: Flex) -> View {
	for c in f.children do mock_require(c.view != nil, "a Row / Column child is a view")
	mock_log("flex_create %v %d", f.axis, len(f.children))
	return mock_view("flex")
}

mock_container_init :: proc(h: ^Container_State) {
	h.root = mock_view("container")
	mock_view_of(h.root).box = h
	mock_log("container_init")
}

// Logged by the public setter's name, one line per part.
mock_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	mock_require(parts != {}, "_container_update gets a part")
	if .Color in parts do mock_log("container_set_color %v", h.container.color)
	if .Size in parts do mock_log("container_set_size %v %v", h.container.width, h.container.height)
	if .Pressed in parts do mock_log("container_pressed %v", h.pressed)
}

mock_layout_init :: proc(h: ^Layout_State) {
	mock_require(h.layout.child != nil, "_layout_init gets a child")
	h.root = mock_view("layout")
	mock_log("layout_init %s", mock_view_name(h.layout.child))
}

mock_scroll_init :: proc(h: ^Scroll_State) {
	mock_require(h.scroll.child != nil, "_scroll_init gets a child")
	h.root = mock_view("scroll")
	mock_log("scroll_init %s", mock_view_name(h.scroll.child))
}

// "scroll_child old -> new"; old's scope retires as a page's would.
mock_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	mock_require(old != nil && old != h.scroll.child && old_scope != nil && old_scope.detached && old_scope != h.child_scope, "_scroll_set_child gets a detached old child")
	mock_log("scroll_child %s -> %s", mock_view_name(old), mock_view_name(h.scroll.child))
	mock_retire(old_scope)
}

// "scroll_content w h in w h" (the content in the viewport), "scroll_to y".
mock_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	mock_require(parts != {}, "_scroll_update gets a part")
	if .Content in parts do mock_log("scroll_content %v %v in %v %v", h.content.x, h.content.y, h.viewport.x, h.viewport.y)
	if .Offset in parts {
		mock_require(h.offset >= 0 && h.offset <= max(h.content.y - h.viewport.y, 0), "_scroll_update gets an offset inside the content")
		mock_log("scroll_to %v", h.offset)
	}
}

// The platform laid the Layout out at w × h, reported the way the backends do.
mock_layout :: proc(h: ^Layout_State, w, hh: f64) {
	layout_notify(h, w, hh)
}

mock_label_init :: proc(h: ^Label_State) {
	h.root = mock_view("label", h.label.text)
	mock_view_of(h.root).style = h.label.style
	mock_log("label_init %s", h.label.text)
}

mock_label_update :: proc(h: ^Label_State, parts: Label_Parts) {
	mock_require(parts == {.Text}, "_label_update gets the text")
	mock_view_of(h.root).text = strings.clone(h.label.text, mock_allocator())
	mock_log("label_set_text %s", h.label.text)
}

mock_input_init :: proc(h: ^Input_State) {
	h.root = mock_view("input", h.input.text)
	if h.input.lines > 1 do mock_log("input_init %s lines %d", h.input.text, h.input.lines)
	else if h.input.keyboard == .Text && !h.input.secure do mock_log("input_init %s", h.input.text)
	else do mock_log("input_init %s %v%s", h.input.text, h.input.keyboard, h.input.secure ? " secure" : "")
}

// ---- the stock controls (controls.odin) ----

mock_toggle_init :: proc(h: ^Toggle_State) {
	h.root = mock_view("toggle", h.toggle.label)
	mock_log("toggle_init %v %s %v", h.toggle.kind, h.toggle.label, h.toggle.on)
}

mock_toggle_update :: proc(h: ^Toggle_State, parts: Toggle_Parts) {
	mock_require(parts == {.On} || parts == {.Enabled}, "_toggle_update gets one part")
	if .On in parts do mock_log("toggle_set_on %s %v", h.toggle.label, h.toggle.on)
	else do mock_log("toggle_set_enabled %s %v", h.toggle.label, !h.disabled)
}

mock_select_init :: proc(h: ^Select_State) {
	mock_require(h.silent, "_select_init runs silent")
	h.root = mock_view("select")
	mock_log("select_init %v %d", h.select.options, h.select.selected)
}

mock_select_update :: proc(h: ^Select_State, parts: Select_Parts) {
	mock_require(.Enabled in parts || h.silent, "_select_update of the options or selection runs silent")
	if .Options in parts do mock_log("select_set_options %v", h.select.options)
	if .Selected in parts do mock_log("select_set_selected %d", h.select.selected)
	if .Enabled in parts do mock_log("select_set_enabled %v", !h.disabled)
}

mock_slider_init :: proc(h: ^Slider_State) {
	mock_require(h.silent, "_slider_init runs silent")
	h.root = mock_view("slider")
	s := h.slider
	mock_log("slider_init %v %v %v %v", s.min, s.max, s.value, s.step)
}

mock_slider_update :: proc(h: ^Slider_State, parts: Slider_Parts) {
	mock_require(.Enabled in parts || h.silent, "_slider_update of the value runs silent")
	if .Value in parts do mock_log("slider_set_value %v", h.slider.value)
	if .Enabled in parts do mock_log("slider_set_enabled %v", !h.disabled)
}

mock_segmented_init :: proc(h: ^Segmented_State) {
	mock_require(h.silent, "_segmented_init runs silent")
	h.root = mock_view("segmented")
	mock_log("segmented_init %v %d", h.segmented.options, h.segmented.selected)
}

mock_segmented_update :: proc(h: ^Segmented_State, parts: Segmented_Parts) {
	mock_require(.Enabled in parts || h.silent, "_segmented_update of the selection runs silent")
	if .Selected in parts do mock_log("segmented_set_selected %d", h.segmented.selected)
	if .Enabled in parts do mock_log("segmented_set_enabled %v", !h.disabled)
}

mock_menu_show :: proc(h: ^Menu_State) {
	mock_require(g_menu == h && mock.menu == nil && h.anchor != nil, "_menu_show gets the one shown menu")
	mock.menu = h
	b := strings.builder_make(context.temp_allocator)
	for it, i in h.menu.items {
		if i > 0 do strings.write_string(&b, ",")
		strings.write_string(&b, it.title)
		if it.destructive do strings.write_string(&b, "!")
		if it.disabled do strings.write_string(&b, "-")
		if it.checked do strings.write_string(&b, "*")
	}
	mock_log("menu_show %s %s %v %v %v %v", mock_view_name(h.anchor), strings.to_string(b), h.rect.x, h.rect.y, h.rect.w, h.rect.h)
}

mock_menu_close :: proc(h: ^Menu_State) {
	mock_require(g_menu != h && mock.menu == h, "_menu_close gets the shown menu, already out of g_menu")
	mock.menu = nil
	mock_log("menu_close")
}

// The user picked item `index` of the shown menu, or dismissed it (-1), as the platform's
// callback, bracketed.
mock_menu_answer :: proc(index: int) {
	h := mock.menu
	mock_require(h != nil, "a menu is shown")
	if h == nil do return
	mock.menu = nil
	callback_enter()
	defer callback_exit()
	menu_notify(h, index)
}

mock_input_text :: proc(h: ^Input_State, allocator := context.allocator) -> string {
	return strings.clone(mock_view_of(h.root).text, allocator)
}

// Win32, GTK and Android report a programmatic set as a change: the core keeps it silent.
mock_input_set_text :: proc(h: ^Input_State, text: string) {
	mock_view_of(h.root).text = strings.clone(text, mock_allocator())
	mock_log("input_set_text %s", text)
	input_notify(h, h.input.on_change)
}

mock_input_focus :: proc(h: ^Input_State, select_all: bool) {
	mock_log("input_focus %s%s", mock_view_of(h.root).text, select_all ? " all" : "")
}

mock_input_unfocus :: proc(h: ^Input_State) {
	mock_log("input_unfocus %s", mock_view_of(h.root).text)
}

mock_button_init :: proc(h: ^Button_State) {
	h.root = mock_view("button", h.button.title)
	b := h.button
	if b.kind == .Default && b.color.a == 0 && b.icon == .None do mock_log("button_init %s", b.title)
	else do mock_log("button_init %s %v %v %v", b.title, b.kind, b.color, b.icon)
}

mock_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	mock_require(parts == {.Title} || parts == {.Enabled} || parts == {.Color}, "_button_update gets one part")
	if .Color in parts {
		mock_log("button_set_color %s %v", h.button.title, h.button.color)
		return
	}
	if .Enabled in parts {
		mock_log("button_set_enabled %s %v", h.button.title, !h.disabled)
		return
	}
	mock_view_of(h.root).text = strings.clone(h.button.title, mock_allocator())
	mock_log("button_set_title %s", h.button.title)
}

mock_canvas_init :: proc(h: ^Canvas_State) {
	h.root = mock_view("canvas")
	mock_log("canvas_init")
}

mock_render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool {
	h := Canvas_State{}
	p := Painter{h = &h}
	offscreen_draw(&p, draw, user)
	return true
}

mock_canvas_redraw :: proc(h: ^Canvas_State) {
	mock_log("canvas_redraw")
}

mock_canvas_focus :: proc(h: ^Canvas_State) {
	mock_require(h.canvas.on_key != nil, "_canvas_focus gets a canvas with on_key")
	mock_log("canvas_focus")
}

mock_canvas_tooltip :: proc(h: ^Canvas_State, text: string, rect: [4]f64) {
	if text == "" do mock_log("canvas_tooltip off")
	else do mock_log("canvas_tooltip %s %v", text, rect)
}

mock_canvas_cursor :: proc(h: ^Canvas_State, c: Cursor, over: bool) {
	mock_log("canvas_cursor %v%s", c, over ? "" : " left")
}

// A nil canvas logs as tip_bubble_hide.
mock_tip_bubble :: proc(h: ^Canvas_State, text: string, rect: [4]f64) {
	if h == nil {
		mock_log("tip_bubble_hide")
		return
	}
	mock_require(scope_live(h.scope), "_tip_bubble gets a live canvas")
	mock_log("tip_bubble_show %s %v", text, rect)
}

mock_view_set_tooltip :: proc(v: View, text: string) {
	mock_log("view_set_tooltip %s %s", mock_view_of(v).kind, text)
}

mock_image_init :: proc(h: ^Image_State) {
	h.root = mock_view("image")
	mock_log("image_init")
}

mock_image_set_bitmap :: proc(h: ^Image_State) {
	mock_log("image_set_bitmap %v", h.bitmap != nil)
}

// The "image" is its size: two bytes, width and height.
mock_bitmap_decode :: proc(b: ^Bitmap, data: []u8) -> bool {
	if !mock.decode_ok || len(data) < 2 {
		mock_log("bitmap_decode refused")
		return false
	}
	b.width, b.height = int(data[0]), int(data[1])
	mock_log("bitmap_decode %dx%d", b.width, b.height)
	return true
}

mock_bitmap_free :: proc(b: ^Bitmap) {
	mock_log("bitmap_free %dx%d", b.width, b.height)
}

// The pixels' first byte stands for the image; the native is the bitmap's own address. A set
// (native already made) logs as bitmap_set_rgba.
mock_bitmap_rgba :: proc(b: ^Bitmap, pixels: []u8) -> bool {
	mock_require(b.rgba && len(pixels) == b.width * b.height * 4, "_bitmap_rgba gets width * height * 4 bytes")
	if b.native != nil {
		mock_require(b.native == rawptr(b), "_bitmap_rgba sets only a bitmap it made")
		mock_log("bitmap_set_rgba %dx%d %d", b.width, b.height, pixels[0])
		return true
	}
	mock_log("bitmap_rgba %dx%d %d", b.width, b.height, pixels[0])
	if mock.decode_ok do b.native = rawptr(b)
	return mock.decode_ok
}

mock_font_load :: proc(f: ^Font, data: []u8) -> bool {
	mock_log("font_load %s", f.family)
	return mock.font_ok
}

mock_font_free :: proc(f: ^Font) {
	mock_log("font_free %s", f.family)
}

mock_asset_read :: proc(path: string, allocator := context.allocator) -> []u8 {
	mock_log("asset_read %s", path)
	return slice.clone(mock.asset, allocator)
}

mock_fetch_start :: proc(f: ^Fetch) {
	append(&mock.fetches, f)
	mock_log("fetch_start %s", f.url)
}

mock_clipboard_set :: proc(text: string) -> bool {
	mock_log("clipboard_set %s", text)
	return true
}

mock_quit :: proc() {
	mock_log("quit")
}

mock_open_url :: proc(url: string) -> bool {
	mock_log("open_url %s", url)
	return true
}

mock_open_settings :: proc(actions: []string) -> bool {
	mock_log("open_settings %v", actions)
	return true
}

mock_dialog_show :: proc(h: ^Dialog_State) {
	mock_require(slice.contains(g_dialogs[:], h) && h.scope != nil && h.body != nil, "_dialog_show gets a built dialog in g_dialogs")
	if h.dialog.modal do h.scrim = rawptr(h) // what a test taps (dialog_scrim_notify); no view
	mock_log("dialog_show %s", h.dialog.title)
}

mock_dialog_close :: proc(h: ^Dialog_State) {
	mock_require(!slice.contains(g_dialogs[:], h) && h.scope != nil, "_dialog_close gets a shown dialog already out of g_dialogs")
	mock.modal_after_close = dialog_top_modal() // what a backend reads to restore the page
	mock_log("dialog_close %s", h.dialog.title)
	mock_retire(h.scope)
}

mock_dialog_set_hidden :: proc(h: ^Dialog_State, hidden: bool) {
	mock_require(h.hidden == hidden, "_dialog_set_hidden after the core set the flag")
	mock_log("dialog_set_hidden %s %v", h.dialog.title, hidden)
}

mock_view_set_hidden :: proc(v: View, hidden: bool) {
	mock_require(v != nil, "_view_set_hidden gets a view")
	mock_view_of(v).hidden = hidden
	mock_log("%s %s", hidden ? "hide" : "show", mock_view_name(v))
}

// Logged as "place <view> x y w h".
mock_view_place :: proc(v: View, r: Rect) {
	mock_require(v != nil && r.w >= 0 && r.h >= 0, "_view_place gets a view and a size")
	mock_log("place %s %v %v %v %v", mock_view_name(v), r.x, r.y, r.w, r.h)
}

// 8 per character by 20 for a label (headless_label_metrics: its spacing and line height), a button 16 wider and 32 high, a field 120 by 28; the
// FAB and the tab bar as Material's.
mock_view_measure :: proc(v: View) -> [2]f64 {
	m := mock_view_of(v)
	n := f64(strings.rune_count(m.text))
	switch m.kind {
	case "label":
		cw, lh := headless_label_metrics(m.style)
		return {cw * n, lh}
	case "button": return {8 * n + 16, 32}
	case "input":  return {120, 28}
	case "toggle": return {8 * n + 48, 32}
	case "select", "slider": return {120, 32}
	case "segmented": return {200, 32}
	case "fab":    return {56, 56}
	case "tabbar": return {0, 56}
	}
	return {}
}

// A wrapping label: 8 per character, its lines broken at `width`, 20 per line.
mock_label_measure_wrapped :: proc(h: ^Label_State, width: f64) -> f64 {
	mock_require(h.label.wrap, "_label_measure_wrapped gets a wrapping label")
	cw, lh := headless_label_metrics(h.label.style)
	return lh * f64(headless_wrapped_lines(h.label.text, width, cw))
}

// The backend's size for the top page's root.
mock_page_size :: proc(w, h: f64) {
	nav_layout_notify(g_nav[len(g_nav) - 1], w, h)
}

mock_view_set_enabled :: proc(v: View, enabled: bool) {
	mock_require(v != nil, "_view_set_enabled gets a view")
	mock_log("%s %s", enabled ? "enable" : "disable", mock_view_name(v))
}

mock_overlay_init :: proc(h: ^Overlay_Handle) {
	mock_require(h.base != nil, "_overlay_init gets a base view")
	h.root = mock_view("overlay")
	mock_log("overlay_init %s", mock_view_name(h.base))
}

// An add logs as overlay_add; a place without one needs the child added to that overlay.
mock_overlay_place :: proc(h: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool) {
	mock_require(h.root != nil && child != nil, "_overlay_place gets a made overlay and a view")
	if add {
		append(&mock.overlaid, [2]View{h.root, child})
		mock_log("overlay_add %s %v %v%s", mock_view_name(child), place.h, place.v, place.sizes ? " sizes" : "")
		return
	}
	added := false
	for p in mock.overlaid do if p == {h.root, child} do added = true
	mock_require(added, "_overlay_place without add gets a child of that overlay")
	mock_log("overlay_place %s bottom %v", mock_view_name(child), place.margin.bottom)
}

mock_overlay_scrim_init :: proc(h: ^Overlay_Handle) {
	mock_require(h.root != nil && h.scrim == nil, "_overlay_scrim_init once per made overlay")
	h.scrim = mock_view("scrim")
	mock_log("overlay_scrim_init")
}

mock_fab_init :: proc(h: ^Fab_Handle) {
	h.root = mock_view("fab", h.fab.title)
	mock_log("fab_init %v %s", h.fab.icon, h.fab.title)
}

mock_tabbar_init :: proc(h: ^Tabbar_Handle) {
	h.root = mock_view("tabbar")
	mock_log("tabbar_init %d %d", len(h.tabs), h.selected)
}

mock_tabbar_select :: proc(h: ^Tabbar_Handle) {
	mock_log("tabbar_select %d", h.selected)
}

mock_post_delayed :: proc(ms: int, t: ^Timer) {
	append(&mock.timers, t)
	mock_log("post_delayed %d", ms)
}

// Queued with the timers (mock_fire_timers runs it). A test posting from a worker thread joins it
// before touching the mock again: nothing here is locked.
mock_post_timer :: proc(t: ^Timer) {
	append(&mock.timers, t)
	mock_log("post_timer")
}

mock_theme_system_dark :: proc() -> bool {
	return mock.system_dark
}

mock_theme_system_accent :: proc() -> Color {
	return mock.system_accent
}

mock_theme_apply_mode :: proc() {
	mock_log("theme_apply_mode %v", g_theme.mode)
}

mock_theme_recolor :: proc() {
	mock_log("theme_recolor %v", g_dark)
}

// ---- scripted pages and dialogs ----

// A test page: mock_page(&mp) makes a Page whose build does what the fields ask, in this order,
// and returns a label with the page's name; build and on_pop log themselves.
Mock_Page :: struct {
	name:         string,
	actions:      []Action,
	title:        string,       // build: page_set_title (the bar must not hear of it yet)
	build_actions: []Action,    // build: page_set_actions (neither)
	push:         ^Page,        // build: push (queued until this page is shown)
	dialog:       ^Mock_Dialog, // build: dialog_show (pending until this page is shown)
	close_dialog: bool,         // build: and dialog_close at once
	pop:          bool,         // build: pop (ignored)
	pop_title:    string,       // on_pop: page_set_title (the page is gone: nothing to show)
	pop_actions:  []Action,     // on_pop: page_set_actions (nor this)
	log_covered:  bool,         // on_covered logs itself
	handle:       Page_Handle, // set by build
	label:        Label_Handle,
	pushed:       Page_Handle, // what the push returned
}

mock_page :: proc(mp: ^Mock_Page) -> Page {
	return {title = mp.name, build = mock_build, user = mp, on_pop = mock_on_pop, actions = mp.actions,
		on_covered = mp.log_covered ? mock_on_covered : nil}
}

mock_on_covered :: proc(user: rawptr, covered: bool) {
	mock_log("%s %s", covered ? "covered" : "uncovered", (^Mock_Page)(user).name)
	mock_require(g_callback_depth > 0, "on_covered runs bracketed")
}

mock_build :: proc(user: rawptr, page: Page_Handle) -> View {
	mp := (^Mock_Page)(user)
	mock_log("build %s", mp.name)
	mp.handle = page
	if mp.title != "" do page_set_title(page, mp.title)
	if mp.build_actions != nil do page_set_actions(page, mp.build_actions)
	if mp.push != nil do mp.pushed = push(mp.push^)
	if mp.dialog != nil {
		mock_show(mp.dialog)
		if mp.close_dialog do dialog_close(mp.dialog.handle)
	}
	if mp.pop do pop()
	mp.label = label_create({text = mp.name})
	return view(mp.label)
}

mock_on_pop :: proc(user: rawptr) {
	mp := (^Mock_Page)(user)
	mock_log("on_pop %s", mp.name)
	mock_require(state(mp.label).label.text == mp.name, "on_pop still sees its page's widgets")
	if mp.pop_title != "" do page_set_title(mp.handle, mp.pop_title)
	if mp.pop_actions != nil do page_set_actions(mp.handle, mp.pop_actions)
}

Mock_Dialog :: struct {
	name:    string,
	modal:   bool,
	content: View,
	buttons: []Dialog_Button,
	reclose: bool,           // on_close calls dialog_close again (must be a no-op)
	build:   bool,           // Dialog.build makes a label "built" (in the dialog's scope)
	light:   bool,
	dismissible: bool,
	handle:  Dialog_Handle, // set by mock_show
	built:   Label_Handle,
}

mock_show :: proc(md: ^Mock_Dialog) -> Dialog_Handle {
	md.handle = dialog_show({title = md.name, content = md.content, buttons = md.buttons, modal = md.modal, on_close = mock_on_close, user = md,
		build = md.build ? mock_dialog_build : nil, light = md.light, dismissible = md.dismissible})
	return md.handle
}

mock_dialog_build :: proc(user: rawptr, handle: Dialog_Handle) -> View {
	md := (^Mock_Dialog)(user)
	h := state(handle)
	mock_require(h.scope != nil && g_scope_override == h.scope, "Dialog.build runs in the dialog's scope")
	md.built = label_create({text = "built"})
	return view(md.built)
}

mock_on_close :: proc(user: rawptr) {
	md := (^Mock_Dialog)(user)
	mock_log("on_close %s", md.name)
	if md.reclose do dialog_close(md.handle)
}

mock_close_clicked :: proc(_: rawptr, d: Dialog_Handle) {
	dialog_close(d)
}

mock_pop_clicked :: proc(_: rawptr, _: Dialog_Handle) {
	pop()
}

mock_action_clicked :: proc(_: rawptr) {
	mock_log("action")
}

// run with a scripted root page, its startup calls cleared from the log.
mock_launch :: proc(root: ^Mock_Page) {
	run(mock_page(root))
	mock_log_clear()
}
