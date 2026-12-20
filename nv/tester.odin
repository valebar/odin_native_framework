#+build !js
package nv

// Widget tests, as Flutter's flutter_test: an app's own `@(test)` procs build its pages without a
// window, find widgets by their text, key, tooltip or type, tap, type and drag through the
// widgets' own callbacks, press, move and lift fingers (two pinch), and check what shows. The core runs for real (layout, scopes, pages,
// dialogs, the Scaffold) over a headless backend (tester_backend.odin); what can be found is what
// automation_snapshot lists, plus the bar, list rows, the FAB and the tabs.
//
//	@(test)
//	test_counter :: proc(t: ^testing.T) {
//		w := nv.tester_begin(t)
//		defer nv.tester_end(w)
//		nv.tester_run(w, counter_page())
//		nv.expect_finds(w, nv.find_text("0"))
//		nv.tester_tap(w, nv.find_tooltip("Increment"))
//		nv.expect_finds(w, nv.find_text("1"))
//	}
//
// tester_end pops every page, the root's on_pop included, so the app frees what it would after a
// pop, and a view, node or handle left over fails the test; a test that fails early (fail_now, a
// crash) still releases the tester (testing.cleanup).
// Widget tests take a lock for their whole run (the core is package globals), so an app's other
// tests may still run on several threads. Not on the web, where core:testing does not build. Put
// an app's tests in a package of their own (app/tests imports the app as ".."): Odin compiles
// `*_test.odin` files into plain builds too, but never a subfolder.
//
// Time stands still unless the test moves it: tester_pump(w, ms) runs the timers (post_after, the
// SnackBar's, a long press) and the answers (downloads: Tester_Options.http) due by then. A
// canvas draws in frames: tester_run, every action and every pump end with one, and
// tester_settle pumps until no canvas asks again. Everything else (labels, layout, pages) changes
// at once, as on every backend.
//
// The window is Tester_Options' size with a 56-point bar on top (title, back / menu button,
// actions; Flutter's AppBar); text is measured as 8 points per character by 20 per line, so
// sizes are the same on every host. Pixels are never drawn.
//
// Every action ends with a layout check, as Flutter's overflow error: a Row / Column whose fixed
// children need more than it has, or a label or a button cut short, fails the test at the
// action's line (once, until it fits again). Tester_Options.allow_overflow turns it off.

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:math"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"

// A running widget test (tester_begin). One at a time: the core is package globals.
Tester :: struct {
	t: ^testing.T,
}

Tester_Options :: struct {
	width, height: f64, // the window, the bar included; 0 = 400 × 600
	system_dark:   bool,  // the OS's appearance (tester_set_system_dark changes it)
	system_accent: Color,
	assets:        string, // where relative asset paths are read from (bitmap_from_file, font_from_file); "" = nowhere
	// Answers http_get, bitmap_fetch and Image.url on the next pump; `body` is copied. nil: no
	// network (status 0).
	http:          proc(user: rawptr, url: string) -> (status: int, body: []u8),
	// Instead of `http`, for http_request's method, headers and body: answers every download.
	http_request:  proc(user: rawptr, r: Tester_Request) -> (status: int, body: []u8),
	http_user:     rawptr, // both hooks'

	retire:        Tester_Retire,
	retire_ms:     int,  // .Later: how long after the pop or close; 0 = the next pump
	// No layout check: a Row / Column that overflows or a label or button cut short passes.
	allow_overflow: bool,
	// Presses are a mouse's, as on the desktops: no long-press tooltips. Else a finger's.
	mouse:          bool,
}

// A download as Tester_Options.http_request sees it; valid only during the call.
Tester_Request :: struct {
	method:  string, // "GET" for http_get, bitmap_fetch and Image.url
	url:     string,
	headers: string, // "Name: value" lines, each ended by "\n" (tester_request_header reads one)
	body:    []u8,
}

// The value of the request's header `name` (case-insensitive), "" when it has none.
tester_request_header :: proc(r: Tester_Request, name: string) -> string {
	rest := r.headers
	for n, v in http_header_next(&rest) do if strings.equal_fold(n, name) do return v
	return ""
}

// When a popped page's or a closed dialog's widgets are gone, which differs by platform. Before,
// the core already delivers none of their callbacks, but their handles still work.
Tester_Retire :: enum u8 {
	Now,   // at once, when the callback that popped returns: macOS, Android
	Later, // after Tester_Options.retire_ms of fake time: GTK after its slide, Windows after DestroyWindow, iOS after pop()
}

// Starts a widget test on a clean core and a headless window; `tester_run` shows the root page.
// The tester ends with the test (or at tester_end).
tester_begin :: proc(t: ^testing.T, options := Tester_Options{}, loc := #caller_location) -> ^Tester {
	if sync.atomic_load(&g_tester_thread) == sync.current_thread_id() {
		testing.fail_now(t, "nv.tester_begin: this test's tester is still running (tester_end it first)", loc)
	}
	sync.mutex_lock(&g_tester_lock)
	w := new(Tester, nv_heap())
	w.t = t
	g_tester_saved = {g_backend, g_auto_backend, g_draw_mock}
	core_reset()
	g_backend, g_auto_backend, g_draw_mock = HEADLESS_BACKEND, HEADLESS_AUTO, headless_draw
	g_auto.on = true
	size := [2]f64{options.width > 0 ? options.width : 400, options.height > 0 ? options.height : 600}
	headless_begin(size, options)
	g_clock = headless_clock
	g_tester = w
	sync.atomic_store(&g_tester_thread, sync.current_thread_id())
	testing.cleanup(t, tester_cleanup, w)
	return w
}

// Ends the test's app: downloads still waiting fail (status 0), every pushed page pops (on_pop),
// every dialog closes (on_close), then the root page pops too, its on_pop included. Fails the test on views, layout nodes or handles that
// outlived their pages. Nothing works on `w` after; bitmaps and fonts may still be freed. Defer it
// right after tester_begin: the test's end runs it otherwise (testing.cleanup), but only after the
// test proc returned, when pages' user data on its stack is gone.
tester_end :: proc(w: ^Tester, loc := #caller_location) {
	if w == nil || g_tester != w do return
	t := w.t
	headless_fail_fetches()
	core_teardown(root_pops = true)
	headless_retire_parked()
	testing.expectf(t, len(g_headless.views) == 0, "nv.tester_end: %d views outlived their pages", len(g_headless.views), loc = loc)
	headless_end()
	testing.expectf(t, len(g_nodes) == 0, "nv.tester_end: %d layout nodes outlived their pages", len(g_nodes), loc = loc)
	testing.expectf(t, g_progress == nil && g_scaffolds == nil && g_canvas_lists == nil, "nv.tester_end: a progress, scaffold or canvas list outlived its page", loc = loc)
	used := core_slots_used()
	testing.expectf(t, used == 0, "nv.tester_end: %d handles outlived their pages", used, loc = loc)
	core_free()
	tester_release()
}

// Shows `p` as the root page, as `run` does in an app (once per tester), then draws a frame.
tester_run :: proc(w: ^Tester, p: Page, loc := #caller_location) {
	if !tester_live(w, loc) do return
	run(p, loc)
	tester_frame(w, loc)
}

// Moves the fake clock `ms` on, running the timers and answers due by then in order, then draws
// a frame. 0 only draws.
tester_pump :: proc(w: ^Tester, ms := 0, loc := #caller_location) {
	if !tester_live(w, loc) do return
	headless_advance(g_headless.now + i64(max(ms, 0)))
	tester_frame(w, loc)
}

// Pumps 16 ms frames until no canvas asks to draw again and nothing is due: Flutter's
// pumpAndSettle. A canvas that redraws itself every frame (a spinning progress) never settles:
// after `timeout_ms` of fake time the test fails. Timers further ahead are not waited for.
tester_settle :: proc(w: ^Tester, timeout_ms := 10_000, loc := #caller_location) -> bool {
	if !tester_live(w, loc) do return false
	for waited := 0; headless_busy(); waited += 16 {
		if waited >= timeout_ms {
			testing.expectf(w.t, false, "nv.tester_settle: still drawing after %d ms (a canvas that redraws every frame?)", timeout_ms, loc = loc)
			return false
		}
		tester_pump(w, 16, loc)
	}
	return true
}

// The fake clock: milliseconds since tester_begin.
tester_now :: proc(w: ^Tester) -> int {
	return int(g_headless.now)
}

// Resizes the window: the top page lays out again and set_window_size_handler hears of it.
tester_resize :: proc(w: ^Tester, width, height: f64, loc := #caller_location) {
	if !tester_live(w, loc) do return
	g_headless.size = {width, height}
	headless_bar_update()
	headless_size_top()
	window_size_notify(width, height)
	tester_frame(w, loc)
}

// Flips the OS's appearance: a theme in .System mode goes dark or light, and the app's
// Theme.on_change runs.
tester_set_system_dark :: proc(w: ^Tester, dark: bool, loc := #caller_location) {
	if !tester_live(w, loc) do return
	g_headless.dark = dark
	theme_notify()
	tester_frame(w, loc)
}

// The system's word on the app, as iOS and Android send it (set_lifecycle_handler); nothing else
// changes. Then a frame.
tester_lifecycle :: proc(w: ^Tester, state: App_State, loc := #caller_location) {
	if !tester_live(w, loc) do return
	lifecycle_notify(state)
	tester_frame(w, loc)
}

// The system ends the app: the quit handler runs, once (set_quit_handler). The pages stay up until
// tester_end, as the process would end with them.
tester_system_quit :: proc(w: ^Tester, loc := #caller_location) {
	if !tester_live(w, loc) do return
	quit_notify()
	tester_frame(w, loc)
}

// Shows the soft keyboard `inset` points high over the window's bottom, as iOS reports it (0 hides
// it): keyboard_inset answers it, and the top page ends above it, laid out again.
tester_set_keyboard_inset :: proc(w: ^Tester, inset: f64, loc := #caller_location) {
	if !tester_live(w, loc) do return
	keyboard_notify(max(inset, 0))
	headless_size_top()
	tester_frame(w, loc)
}

// Android's new Activity in the same process (a night mode flip, the launcher icon after Back on
// the root): pushed pages pop (on_pop), the root's dialogs close (on_close), and the root is
// built again in a new scope without an on_pop of its own, so handles to its old widgets die.
// Then a frame.
tester_relaunch :: proc(w: ^Tester, loc := #caller_location) {
	if !tester_live(w, loc) do return
	if len(g_nav) == 0 {
		testing.expect(w.t, false, "nv.tester_relaunch before tester_run", loc = loc)
		return
	}
	relaunch :: proc() {
		callback_enter()
		defer callback_exit()
		nav_relaunch_root()
		nav_show_root()
	}
	relaunch()
	tester_frame(w, loc)
}

// How a widget looks: its own style over the theme's, as the headless platform shows it.
Tester_Style :: struct {
	// A label's, a button's, a field's or the bar title's. A zero color is the palette's text color
	// (the platforms' default follows light / dark; a button's may be the accent on iOS, GTK and
	// the web), a Default weight the widget's own (bold for a heading and the bar title); a zero
	// size is the platform's default.
	text:         Text_Style,
	background:   Color, // a Container's (alpha 0: none)
	border_color: Color,
	border_width: f64,
	radius:       f64,
}

// The look of the one element `f` finds: a label, a button, a field, the bar's title or a
// Container (find_widget). Fails the test for anything else (list rows, canvas text).
tester_style :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> (Tester_Style, bool) {
	text :: proc(t: Text_Style, bold: bool) -> Text_Style {
		t := t
		if t.color.a == 0 do t.color = theme_palette().text
		t.weight = text_weight(t.weight, bold)
		return t
	}
	e, ok := tester_element(w, f, loc)
	if !ok do return {}, false
	if e.view == View(g_headless.bar) && e.kind == .Label do return {text = text(theme_bar_title(), true)}, true
	if aw, found := auto_widget_of(e.view); found {
		#partial switch aw.kind {
		case .Label:  h := (^Label_State)(aw.ptr); return {text = text(h.label.style, h.label.heading)}, true
		case .Button: return {text = text((^Button_State)(aw.ptr).button.style, false)}, true
		case .Input:  return {text = text((^Input_State)(aw.ptr).input.style, false)}, true
		}
	}
	if n := g_nodes[e.view]; n != nil {
		if box, is_box := n.kind.(Node_Box); is_box {
			c := box.c
			return {background = c.color, border_color = c.border_color, border_width = c.border_width, radius = c.radius}, true
		}
	}
	testing.expectf(w.t, false, "nv.tester_style: %s has no style here: only labels, buttons, fields, the bar's title and Containers have (not list rows or canvas text)", finder_string(f), loc = loc)
	return {}, false
}

// What the app last put on the clipboard (clipboard_set_text), opened (open_url), and whether it
// called quit.
tester_clipboard :: proc(w: ^Tester) -> string { return g_headless.clipboard }
tester_opened_url :: proc(w: ^Tester) -> string { return g_headless.url }
tester_quit_called :: proc(w: ^Tester) -> bool { return g_headless.quit }

// ---- finders ----

// What a finder matches an element by. Text: the text of a label, a button, a field (or its
// placeholder while empty), drawn text, a tab or a text-only bar action; Type: the element's
// type, else its kind's Flutter widget (Text, ElevatedButton, TextField, IconButton, Scrollable,
// InkWell); Widget: a handle's own view.
Find_By :: enum u8 { Text, Text_Containing, Key, Tooltip, Type, Kind, Widget }

Find_Match :: struct {
	by:    Find_By,
	value: string,
	kind:  Auto_Kind,
	view:  View,
}

// Flutter's Finder: what to look for (`match`), optionally only inside an element `within`
// matches (find.descendant), only where a tap reaches it (hitTestable) and only one of the
// matches (at).
Finder :: struct {
	match:  Find_Match,
	within: Maybe(Find_Match),
	hit:    bool,
	index:  Maybe(int), // negative counts from the end
}

find_text :: proc(text: string) -> Finder { return {match = {by = .Text, value = text}} }
find_text_containing :: proc(text: string) -> Finder { return {match = {by = .Text_Containing, value = text}} }
find_key :: proc(key: string) -> Finder { return {match = {by = .Key, value = key}} }
find_tooltip :: proc(tooltip: string) -> Finder { return {match = {by = .Tooltip, value = tooltip}} }
find_type :: proc(type: string) -> Finder { return {match = {by = .Type, value = type}} }
find_kind :: proc(kind: Auto_Kind) -> Finder { return {match = {by = .Kind, kind = kind}} }

// The widget behind a handle (any kind: a Container, a list, a canvas too); a dead handle finds
// nothing.
find_widget :: proc(handle: Handle($T), loc := #caller_location) -> Finder {
	return {match = {by = .Widget, view = view_of(handle, "find_widget", loc)}}
}

// `inner`'s matches that are inside one of `outer`'s (itself left out): in its view, or drawn
// inside it on the same canvas. `outer`'s own `within`, `hit` and `index` are not used.
find_within :: proc(outer, inner: Finder) -> Finder {
	f := inner
	f.within = outer.match
	return f
}

// Only the matches a tap at their centre reaches (nothing covers them there).
find_hit :: proc(f: Finder) -> Finder {
	f := f
	f.hit = true
	return f
}

// Only match `index` in screen order (the bar, then the widgets in creation order, a canvas's
// items in draw order); -1 is the last.
find_at :: proc(f: Finder, index: int) -> Finder {
	f := f
	f.index = index
	return f
}

// What `f` finds now. The elements are valid until the next tester call that acts.
tester_find :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> []Auto_Element {
	if !tester_live(w, loc) do return nil
	headless_sync()
	els := automation_snapshot(context.temp_allocator)
	return tester_eval(els, f, context.temp_allocator)[:]
}

tester_count :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> int {
	return len(tester_find(w, f, loc))
}

// The one element `f` finds; fails the test when it finds none or several.
tester_element :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> (Auto_Element, bool) {
	els := tester_find(w, f, loc)
	if len(els) == 1 do return els[0], true
	if g_tester == w do testing.expectf(w.t, false, "found %d %s, want exactly 1; on screen:\n%s", len(els), finder_string(f), tester_dump(w), loc = loc)
	return {}, false
}

// The text of the one element `f` finds: a field's value, a label's or a button's text.
tester_text :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> string {
	e, _ := tester_element(w, f, loc)
	return e.text
}

// Flutter's findsOneWidget / findsNWidgets: fails unless `f` finds exactly `count`.
expect_finds :: proc(w: ^Tester, f: Finder, count := 1, loc := #caller_location) -> bool {
	n := tester_count(w, f, loc)
	if n == count do return true
	if g_tester == w do testing.expectf(w.t, false, "found %d %s, want %d; on screen:\n%s", n, finder_string(f), count, tester_dump(w), loc = loc)
	return false
}

// findsNothing.
expect_finds_nothing :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> bool {
	return expect_finds(w, f, 0, loc)
}

// findsWidgets: at least one.
expect_finds_some :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> bool {
	n := tester_count(w, f, loc)
	if n > 0 do return true
	if g_tester == w do testing.expectf(w.t, false, "found no %s; on screen:\n%s", finder_string(f), tester_dump(w), loc = loc)
	return false
}

// ---- actions: each ends with a frame ----

// Taps the centre of the one element `f` finds, as a click would: a button's on_click, a field's
// focus, a canvas's Down and Up, a list row's on_select, a bar button, a tab, the FAB. False when
// nothing there takes a tap; a warning when something covers the element there.
tester_tap :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> bool {
	e, ok := tester_element(w, f, loc)
	if !ok do return false
	if !e.hit do log.warnf("nv.tester_tap: %s is covered at its centre: the tap goes to what is on top", finder_string(f), location = loc)
	return tester_tap_at(w, e.rect[0] + e.rect[2] / 2, e.rect[1] + e.rect[3] / 2, loc)
}

// Taps a window point (a modal dialog's scrim, an empty spot). A Scroll's barrier there may
// swallow it, as it does a finger's press.
tester_tap_at :: proc(w: ^Tester, x, y: f64, loc := #caller_location) -> bool {
	if !tester_live(w, loc) do return false
	headless_sync()
	for t := tv_of(headless_hit(x, y, true)); t != nil; t = t.parent do if t.kind == .Scroll {
		l := finger_view_local(View(t), {x, y})
		if scroll_press_barrier((^Scroll_State)(t.ptr), l.x, l.y) {
			tester_frame(w, loc)
			return true
		}
	}
	taken := automation_tap(x, y)
	tester_frame(w, loc)
	return taken
}

// Picks option `index` of the Select or Segmented `f` finds, as the user would (on_change; a
// Select takes the focus, then its on_pick, the current option's too). Fails the test for anything
// else or a disabled one.
tester_select :: proc(w: ^Tester, f: Finder, index: int, loc := #caller_location) -> bool {
	aw, ok := tester_control(w, f, "tester_select", loc)
	if !ok do return false
	#partial switch aw.kind {
	case .Select:
		h := (^Select_State)(aw.ptr)
		if !h.disabled {
			headless_chrome_tap(h.root) // the click that opens it
			select_pick_notify(h, index)
			tester_frame(w, loc)
			return true
		}
	case .Segmented:
		h := (^Segmented_State)(aw.ptr)
		if !h.disabled {
			segmented_notify(h, index)
			tester_frame(w, loc)
			return true
		}
	case:
		testing.expectf(w.t, false, "nv.tester_select: %s is not a Select or Segmented", finder_string(f), loc = loc)
		return false
	}
	testing.expectf(w.t, false, "nv.tester_select: %s is disabled", finder_string(f), loc = loc)
	return false
}

// Drags the Slider `f` finds to `value` in `steps` moves (on_change per new value), then lets go
// (on_end). Fails the test for anything else or a disabled one.
tester_slide :: proc(w: ^Tester, f: Finder, value: f64, steps := 4, loc := #caller_location) -> bool {
	aw, ok := tester_control(w, f, "tester_slide", loc)
	if !ok do return false
	if aw.kind != .Slider || (^Slider_State)(aw.ptr).disabled {
		testing.expectf(w.t, false, "nv.tester_slide: %s is %s", finder_string(f), aw.kind != .Slider ? "not a Slider" : "disabled", loc = loc)
		return false
	}
	h := (^Slider_State)(aw.ptr)
	from := h.slider.value
	n := max(steps, 1)
	callback_enter()
	for i in 1..=n do slider_notify(h, from + (value - from) * f64(i) / f64(n), false)
	slider_notify(h, value, true)
	callback_exit()
	tester_frame(w, loc)
	return true
}

// The shown menu's item titles (temp), nil without one.
tester_menu_items :: proc(w: ^Tester) -> []string {
	m := g_menu
	if m == nil do return nil
	out := make([]string, len(m.menu.items), context.temp_allocator)
	for it, i in m.menu.items do out[i] = it.title
	return out
}

// Whether the shown menu's item titled `title` is checked; false without a menu or such an item.
tester_menu_checked :: proc(w: ^Tester, title: string) -> bool {
	if m := g_menu; m != nil do for it in m.menu.items do if it.title == title do return it.checked
	return false
}

// Picks the shown menu's item titled `title` (on_select). Fails the test without a menu, without
// such an item or for a disabled one.
tester_menu_choose :: proc(w: ^Tester, title: string, loc := #caller_location) -> bool {
	m := g_menu
	if !tester_live(w, loc) do return false
	if m == nil {
		testing.expectf(w.t, false, "nv.tester_menu_choose: no menu is shown", loc = loc)
		return false
	}
	for it, i in m.menu.items {
		if it.title != title do continue
		if it.disabled {
			testing.expectf(w.t, false, "nv.tester_menu_choose: %q is disabled", title, loc = loc)
			return false
		}
		callback_enter()
		menu_notify(m, i)
		callback_exit()
		tester_frame(w, loc)
		return true
	}
	testing.expectf(w.t, false, "nv.tester_menu_choose: the menu has no %q", title, loc = loc)
	return false
}

// Dismisses the shown menu (a tap outside, Escape): nothing is called. False without one.
tester_menu_dismiss :: proc(w: ^Tester, loc := #caller_location) -> bool {
	m := g_menu
	if !tester_live(w, loc) || m == nil do return false
	callback_enter()
	menu_notify(m, -1)
	callback_exit()
	tester_frame(w, loc)
	return true
}

@(private)
tester_control :: proc(w: ^Tester, f: Finder, name: string, loc: runtime.Source_Code_Location) -> (Auto_Widget, bool) {
	e, ok := tester_element(w, f, loc)
	if !ok do return {}, false
	aw, found := auto_widget_of(e.view)
	if !found {
		testing.expectf(w.t, false, "nv.%s: %s is not a control", name, finder_string(f), loc = loc)
		return {}, false
	}
	headless_sync()
	return aw, true
}

// Taps the field `f` finds and replaces its text, as typing would (on_change); `submit` then
// presses Enter (on_submit). Fails the test for anything but a field a tap reaches.
tester_enter_text :: proc(w: ^Tester, f: Finder, text: string, submit := false, loc := #caller_location) -> bool {
	// The tap frees the temp allocator, where the caller may have made `f` and `text`.
	fc := finder_clone(f)
	defer finder_delete(fc)
	typed := strings.clone(text, nv_heap())
	defer delete(typed, nv_heap())
	e, ok := tester_element(w, fc, loc)
	if !ok do return false
	if e.kind != .Field || !e.hit {
		testing.expectf(w.t, false, "nv.tester_enter_text: %s is %s", finder_string(fc), e.kind != .Field ? "not a text field" : "covered: typing would not reach it", loc = loc)
		return false
	}
	tester_tap(w, fc, loc)
	if !automation_enter_text(typed) {
		testing.expectf(w.t, false, "nv.tester_enter_text: %s took no focus", finder_string(fc), loc = loc)
		return false
	}
	if aw, found := auto_widget_of(g_headless.focus); submit && found && aw.kind == .Input {
		h := (^Input_State)(aw.ptr)
		input_notify(h, h.input.on_submit)
	}
	tester_frame(w, loc)
	return true
}

// Drags from the centre of the one element `f` finds by (dx, dy) points over `ms`, as a finger
// would (tester_press, tester_move, tester_up): a native list or a Scroll scrolls (the content follows the
// finger: a negative dy shows what is below), a canvas gets Down, Moves and Up (a Canvas_List
// scrolls, or pulls to refresh at its top). The clock moves `ms` on. False when nothing there
// takes a drag (a canvas without on_pointer: tester_scroll is the wheel).
tester_drag :: proc(w: ^Tester, f: Finder, dx, dy: f64, ms := 300, loc := #caller_location) -> bool {
	e, ok := tester_element(w, f, loc)
	if !ok do return false
	return tester_drag_at(w, e.rect[0] + e.rect[2] / 2, e.rect[1] + e.rect[3] / 2, dx, dy, ms, loc)
}

tester_drag_at :: proc(w: ^Tester, x, y, dx, dy: f64, ms := 300, loc := #caller_location) -> bool {
	g := tester_press_at(w, x, y, loc)
	fg := finger_of(g.id)
	if fg == nil do return false
	taken := fg.list != nil || (fg.canvas != nil && fg.canvas.canvas.on_pointer != nil)
	tester_move(w, g, dx, dy, ms, loc)
	tester_up(w, g, loc)
	return taken
}

// The mouse wheel (or, with `touchpad`, two fingers on a touchpad) over the centre of the one
// element `f` finds: a canvas's on_scroll gets (dx, dy) with the point as its Scroll_Source, a
// native list or a Scroll moves by dy. Positive dy shows what is below. False when nothing there scrolls.
tester_scroll :: proc(w: ^Tester, f: Finder, dx, dy: f64, touchpad := false, loc := #caller_location) -> bool {
	e, ok := tester_element(w, f, loc)
	if !ok do return false
	return tester_scroll_at(w, e.rect[0] + e.rect[2] / 2, e.rect[1] + e.rect[3] / 2, dx, dy, touchpad, loc)
}

tester_scroll_at :: proc(w: ^Tester, x, y, dx, dy: f64, touchpad := false, loc := #caller_location) -> bool {
	if !tester_live(w, loc) do return false
	headless_sync()
	hv := headless_hit(x, y, true)
	taken := false
	// A canvas without on_scroll passes the wheel on, as on every platform (to a Scroll around it).
	if aw, ok := auto_widget_above(hv); ok && aw.kind == .Canvas && (^Canvas_State)(aw.ptr).canvas.on_scroll != nil {
		h := (^Canvas_State)(aw.ptr)
		l := finger_local(h, {x, y})
		canvas_scroll_notify(h, dx, dy, {l.x, l.y, true, touchpad})
		taken = true
	} else {
		for t := tv_of(hv); t != nil; t = t.parent do if t.kind == .List || t.kind == .Scroll {
			if t.kind == .Scroll {
				sh := (^Scroll_State)(t.ptr)
				l := finger_view_local(View(t), {x, y})
				if abs(dx) > abs(dy) && scroll_hwheel_notify(sh, l.x, l.y, dx) do taken = true // Scroll.hwheel's
				else do headless_scroll_by(t, dy)
			} else {
				t.scroll += dy
				headless_sync()
			}
			taken = true
			break
		}
	}
	tester_frame(w, loc)
	return taken
}

// ---- gestures: fingers the test moves itself ----

// A finger (or the mouse) that is down, from tester_press: Flutter's TestGesture. Move it with
// tester_move, end it with tester_up or tester_cancel. A second finger on a pressed canvas with
// on_scale pinches (on_scale Down, a Move as either moves, Up when one lifts or is cancelled);
// on_pointer hears neither during it, then, as on Android, the finger still down (Moves, its Up),
// or Cancel after a cancel. Without on_scale it is ignored. At most five.
Tester_Gesture :: struct {
	id: int, // 0: none went down
}

// Puts a finger down at the centre of the one element `f` finds: a canvas gets Down (a touch,
// unless Tester_Options.mouse: held still on a tooltip area for 500 ms, the bubble shows).
tester_press :: proc(w: ^Tester, f: Finder, loc := #caller_location) -> Tester_Gesture {
	e, ok := tester_element(w, f, loc)
	if !ok do return {}
	if !e.hit do log.warnf("nv.tester_press: %s is covered at its centre: the press goes to what is on top", finder_string(f), location = loc)
	return tester_press_at(w, e.rect[0] + e.rect[2] / 2, e.rect[1] + e.rect[3] / 2, loc)
}

tester_press_at :: proc(w: ^Tester, x, y: f64, loc := #caller_location) -> Tester_Gesture {
	if !tester_live(w, loc) do return {}
	headless_sync()
	id := finger_down(x, y)
	if id == 0 do testing.expectf(w.t, false, "nv.tester_press: %d fingers are down already", FINGERS, loc = loc)
	tester_frame(w, loc)
	return {id}
}

// Moves the finger by (dx, dy) over `ms` in 16 ms steps, the clock with it (what comes due runs
// between the steps: a long press); 0 moves it at once. On a native list the content follows it.
tester_move :: proc(w: ^Tester, g: Tester_Gesture, dx, dy: f64, ms := 0, loc := #caller_location) {
	f := tester_finger(w, g, "tester_move", loc)
	if f == nil do return
	from, t0 := f.pos, g_headless.now
	steps := max(1, ms / 16)
	for k in 1 ..= steps {
		headless_advance(t0 + i64(ms * k / steps))
		f = finger_of(g.id)
		if f == nil do break
		finger_move(f, from + [2]f64{dx, dy} * f64(k) / f64(steps))
		if finger_pinching(f) do finger_pinch(.Move)
		tester_frame(w, loc)
	}
}

// Lifts the finger: a canvas gets Up (a pinch's finger ends the pinch); elsewhere a finger that
// stayed within 8 points taps (a button, a list row).
tester_up :: proc(w: ^Tester, g: Tester_Gesture, loc := #caller_location) {
	f := tester_finger(w, g, "tester_up", loc)
	if f == nil do return
	finger_up(f, false)
	tester_frame(w, loc)
}

// The platform takes the finger (a scroll view above, the system): a canvas gets Cancel (a pinch's
// finger ends the pinch with Up, then the press with Cancel, and the other finger is done), nothing taps.
tester_cancel :: proc(w: ^Tester, g: Tester_Gesture, loc := #caller_location) {
	f := tester_finger(w, g, "tester_cancel", loc)
	if f == nil do return
	finger_up(f, true)
	tester_frame(w, loc)
}

// Presses the centre of the one element `f` finds, holds it still for `ms` (the clock moves on)
// and lifts it: a Canvas_List row's long press, a tooltip's bubble (by touch). False when no
// finger went down.
tester_long_press :: proc(w: ^Tester, f: Finder, ms := 600, loc := #caller_location) -> bool {
	g := tester_press(w, f, loc)
	if g.id == 0 do return false
	tester_pump(w, ms, loc)
	tester_up(w, g, loc)
	return true
}

// Two fingers pinch at the centre of the one element `f` finds: they go down on a diagonal 100
// points apart, spread to `scale` times that and turn `rotation` degrees (clockwise) over `ms`, then
// lift. The canvas's on_scale gets Down (1, 1), Moves and Up with about `scale` and `rotation`, its
// on_pointer the first finger's Down and, as it lifts last, its Up. False when it did not pinch (no
// on_scale there); a finger that missed the canvas is cancelled, not lifted, so it taps nothing.
tester_pinch :: proc(w: ^Tester, f: Finder, scale: f64, rotation: f64 = 0, ms := 300, loc := #caller_location) -> bool {
	e, ok := tester_element(w, f, loc)
	if !ok do return false
	c := [2]f64{e.rect[0] + e.rect[2] / 2, e.rect[1] + e.rect[3] / 2}
	at :: proc(scale, degrees: f64) -> [2]f64 {
		a := (45 + degrees) * math.PI / 180
		return 50 * scale * [2]f64{math.cos(a), math.sin(a)}
	}
	v0 := at(1, 0)
	a := tester_press_at(w, c.x - v0.x, c.y - v0.y, loc)
	b := tester_press_at(w, c.x + v0.x, c.y + v0.y, loc)
	pinched := finger_of(b.id) != nil && finger_pinching(finger_of(b.id))
	if pinched {
		s := max(scale, 0.01)
		steps := max(1, ms / 16, int(abs(rotation) / 90) + 1) // each step turns less than half a turn
		t0 := g_headless.now
		for k in 1 ..= steps {
			headless_advance(t0 + i64(ms * k / steps))
			fa, fb := finger_of(a.id), finger_of(b.id)
			if fa == nil || fb == nil || !finger_pinching(fb) do break
			v := at(1 + (s - 1) * f64(k) / f64(steps), rotation * f64(k) / f64(steps))
			finger_move(fa, c - v)
			finger_move(fb, c + v)
			finger_pinch(.Move)
			tester_frame(w, loc)
		}
	}
	// A finger that missed the canvas (a small one) is cancelled: it taps nothing there.
	for g in ([2]Tester_Gesture{b, a}) {
		f := finger_of(g.id)
		if f == nil do continue
		if f.canvas != nil do tester_up(w, g, loc)
		else do tester_cancel(w, g, loc)
	}
	return pinched
}

// Drags the one element `scrollable` finds by `dy` until `f` finds something a tap reaches;
// Flutter's scrollUntilVisible. Fails the test after `max_steps` drags.
tester_scroll_until :: proc(w: ^Tester, f: Finder, scrollable: Finder, dy: f64 = -100, max_steps := 50, loc := #caller_location) -> bool {
	// Each drag frees the temp allocator, where the caller may have made the finders.
	fc, sc := finder_clone(f), finder_clone(scrollable)
	defer finder_delete(fc)
	defer finder_delete(sc)
	for _ in 0 ..< max_steps {
		if tester_count(w, find_hit(fc), loc) > 0 do return true
		if !tester_drag(w, sc, 0, dy, loc = loc) do return false
	}
	if tester_count(w, find_hit(fc), loc) > 0 do return true
	testing.expectf(w.t, false, "nv.tester_scroll_until: no %s after %d drags", finder_string(fc), max_steps, loc = loc)
	return false
}

// The system's back, as the bar's back button or Android's Back key: an open drawer closes, else
// the back handler is asked, else the top page pops. Ignored under a modal dialog.
tester_back :: proc(w: ^Tester, loc := #caller_location) {
	if !tester_live(w, loc) do return
	headless_sync()
	nav_back_notify()
	tester_frame(w, loc)
}

// Presses and releases `key` on the canvas with the keyboard focus (a tap on a canvas with on_key
// takes it, as does canvas_focus). False when none has it or on_key did not take the press.
tester_send_key :: proc(w: ^Tester, key: Key, mods := Modifiers{}, loc := #caller_location) -> bool {
	if !tester_live(w, loc) do return false
	aw, found := auto_widget_of(g_headless.focus)
	if !found || aw.kind != .Canvas do return false
	h := (^Canvas_State)(aw.ptr)
	taken := canvas_key_notify(h, key, true, mods)
	canvas_key_notify(h, key, false, mods)
	tester_frame(w, loc)
	return taken
}

// Ends the oldest file dialog still open (file_open, file_save, folder_open, ..) as the user
// would: .Ok with the chosen `name` (and for an open, the file's `data`), or .Cancelled / .Failed.
// False when none is open.
tester_answer_file :: proc(w: ^Tester, status: File_Status, name := "", data: []u8 = nil, loc := #caller_location) -> bool {
	if !tester_live(w, loc) do return false
	// Detached ones (replaced, or their page popped) already reported .Cancelled: only freed.
	for len(g_headless.files) > 0 && g_headless.files[0].page == nil {
		file_notify(g_headless.files[0], .Cancelled)
		ordered_remove(&g_headless.files, 0)
	}
	if len(g_headless.files) == 0 do return false
	r := g_headless.files[0]
	ordered_remove(&g_headless.files, 0)
	if status == .Ok do file_set_result(r, name, r.save ? nil : slice.clone(data, nv_heap()))
	file_notify(r, status)
	tester_frame(w, loc)
	return true
}

// What is on screen, an element a line (kind, type, text, key, tooltip, rect; "covered" when a
// tap at its centre would miss it): what the failure messages print. In `allocator`.
tester_dump :: proc(w: ^Tester, allocator := context.temp_allocator) -> string {
	if g_tester != w do return ""
	headless_sync()
	b := strings.builder_make(allocator)
	for e in automation_snapshot(context.temp_allocator) {
		fmt.sbprintf(&b, "\t%v", e.kind)
		if e.type != "" do fmt.sbprintf(&b, " %s", e.type)
		if e.text != "" do fmt.sbprintf(&b, " %q", e.text)
		if e.kind == .Field && e.text == "" && e.placeholder != "" do fmt.sbprintf(&b, " placeholder %q", e.placeholder)
		if e.key != "" do fmt.sbprintf(&b, " key %q", e.key)
		if e.tooltip != "" do fmt.sbprintf(&b, " tooltip %q", e.tooltip)
		if e.value != .None do fmt.sbprintf(&b, " %v", e.value)
		fmt.sbprintf(&b, " (%v, %v %v×%v)", e.rect[0], e.rect[1], e.rect[2], e.rect[3])
		if !e.hit do strings.write_string(&b, " covered")
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// ---- internals ----

@(private) g_tester: ^Tester
@(private) g_tester_thread: int // the running test's thread, 0 = none
@(private) g_tester_lock: sync.Mutex
@(private) g_tester_saved: struct {
	backend: Backend,
	auto:    Auto_Backend,
	draw:    proc(format: string, args: ..any),
}

// A frame, then the layout check: overflows that were not there at the last check fail the test.
@(private)
tester_frame :: proc(w: ^Tester, loc: runtime.Source_Code_Location) {
	headless_frame()
	if g_headless.overflow do return
	found := headless_overflows()
	for o in found do if !slice.contains(g_headless.overflowed[:], o.node) {
		testing.expectf(w.t, false, "nv: %s (Tester_Options.allow_overflow turns this check off)", o.message, loc = loc)
	}
	clear(&g_headless.overflowed)
	for o in found do append_auto(&g_headless.overflowed, o.node)
}

@(private)
tester_live :: proc(w: ^Tester, loc: runtime.Source_Code_Location) -> bool {
	if w != nil && g_tester == w do return true
	if w != nil do testing.expect(w.t, false, "nv: this tester has ended", loc = loc)
	return false
}

// The finger `g` is, failing the test when it is not down.
@(private)
tester_finger :: proc(w: ^Tester, g: Tester_Gesture, what: string, loc: runtime.Source_Code_Location) -> ^Finger {
	if !tester_live(w, loc) do return nil
	f := finger_of(g.id)
	if f == nil do testing.expectf(w.t, false, "nv.%s: this gesture is not down (it went up, or never went down)", what, loc = loc)
	return f
}

// The next widget test may start. A stand-in backend (the core's mock) comes back; the platform's
// does not: an app's test that frees a bitmap or a font after the end must not reach a platform
// that never made it.
@(private)
tester_release :: proc() {
	if g_tester_saved.backend.run != _run {
		g_backend, g_auto_backend, g_draw_mock = g_tester_saved.backend, g_tester_saved.auto, g_tester_saved.draw
	}
	g_tester = nil
	g_clock = nil
	sync.atomic_store(&g_tester_thread, 0)
	sync.mutex_unlock(&g_tester_lock)
}

// The test's end. On the test's own thread the app is torn down as tester_end does; a test that
// crashed or called fail_now ends on the runner's thread with the core in an unknown state, which
// is only abandoned (the next tester_begin resets it).
@(private)
tester_cleanup :: proc(data: rawptr) {
	w := (^Tester)(data)
	if g_tester == w {
		if sync.atomic_load(&g_tester_thread) == sync.current_thread_id() {
			tester_end(w)
		} else {
			g_headless = {}
			tester_release()
		}
	}
	free(w, nv_heap())
}

@(private)
tester_eval :: proc(els: []Auto_Element, f: Finder, allocator := context.allocator) -> [dynamic]Auto_Element {
	out := make([dynamic]Auto_Element, allocator)
	outers: [dynamic]Auto_Element
	m, within := f.within.?
	if within do outers = tester_matches(els, m, context.temp_allocator)
	for &e in tester_matches(els, f.match, context.temp_allocator) {
		if f.hit && !e.hit do continue
		if within {
			inside := false
			for &o in outers do if !tester_same(o, e) && automation_contains(&o, &e) {
				inside = true
				break
			}
			if !inside do continue
		}
		append(&out, e)
	}
	if i, ok := f.index.?; ok {
		if i < 0 do i += len(out)
		if i < 0 || i >= len(out) {
			clear(&out)
		} else {
			one := out[i]
			clear(&out)
			append(&out, one)
		}
	}
	return out
}

// The elements `m` matches; a widget's own element, or one made from its view when the snapshot
// has none (a Container, a canvas).
@(private)
tester_matches :: proc(els: []Auto_Element, m: Find_Match, allocator := context.allocator) -> [dynamic]Auto_Element {
	out := make([dynamic]Auto_Element, allocator)
	if m.by != .Widget {
		for e in els do if tester_match(e, m) do append(&out, e)
		return out
	}
	if m.view == nil do return out
	for e in els do if e.view == m.view && e.canvas == nil do append(&out, e)
	if len(out) > 0 do return out
	cut, _, shown := auto_shown(m.view, g_auto_backend.window())
	if !shown do return out
	hv := g_auto_backend.hit(cut[0] + cut[2] / 2, cut[1] + cut[3] / 2, true)
	append(&out, Auto_Element{kind = .View, rect = cut, view = m.view, hit = hv != nil && (hv == m.view || g_auto_backend.within(hv, m.view))})
	return out
}

@(private)
tester_match :: proc(e: Auto_Element, m: Find_Match) -> bool {
	if e.kind == .Barrier do return false
	switch m.by {
	case .Text:            return tester_text_kind(e) && (e.text == m.value || (e.kind == .Field && e.text == "" && e.placeholder == m.value))
	case .Text_Containing: return tester_text_kind(e) && m.value != "" && (strings.contains(e.text, m.value) || (e.kind == .Field && e.text == "" && strings.contains(e.placeholder, m.value)))
	case .Key:             return e.key != "" && e.key == m.value
	case .Tooltip:         return e.tooltip != "" && e.tooltip == m.value
	case .Type:            return tester_type(e) == m.value
	case .Kind:            return e.kind == m.kind
	case .Widget:          return e.view == m.view
	}
	return false
}

// What find.text reaches: not a region's text, which is a reading.
@(private)
tester_text_kind :: proc(e: Auto_Element) -> bool {
	#partial switch e.kind {
	case .Text, .Label, .Button, .Field, .Control, .Chrome: return true
	}
	return false
}

// The element's type, else its kind's Flutter widget.
@(private)
tester_type :: proc(e: Auto_Element) -> string {
	if e.type != "" do return e.type
	#partial switch e.kind {
	case .Text, .Label: return "Text"
	case .Button:       return "ElevatedButton"
	case .Field:        return "TextField"
	case .Chrome:       return "IconButton"
	case .Scrollable:   return "Scrollable"
	case .Control:      return "InkWell"
	}
	return ""
}

@(private)
tester_same :: proc(a, b: Auto_Element) -> bool {
	return a.kind == b.kind && a.view == b.view && a.canvas == b.canvas && a.seq == b.seq && a.rect == b.rect
}

// A copy of `f` whose strings (nv_heap) outlive the temp allocator; finder_delete frees them.
@(private)
finder_clone :: proc(f: Finder) -> Finder {
	f := f
	f.match.value = strings.clone(f.match.value, nv_heap())
	if m, ok := f.within.?; ok {
		m.value = strings.clone(m.value, nv_heap())
		f.within = m
	}
	return f
}

@(private)
finder_delete :: proc(f: Finder) {
	delete(f.match.value, nv_heap())
	if m, ok := f.within.?; ok do delete(m.value, nv_heap())
}

@(private)
finder_string :: proc(f: Finder) -> string {
	match_string :: proc(m: Find_Match) -> string {
		switch m.by {
		case .Text:            return fmt.tprintf("text %q", m.value)
		case .Text_Containing: return fmt.tprintf("text containing %q", m.value)
		case .Key:             return fmt.tprintf("key %q", m.value)
		case .Tooltip:         return fmt.tprintf("tooltip %q", m.value)
		case .Type:            return fmt.tprintf("type %s", m.value)
		case .Kind:            return fmt.tprintf("kind %v", m.kind)
		case .Widget:          return m.view == nil ? "dead widget" : "widget"
		}
		return ""
	}
	s := match_string(f.match)
	if m, ok := f.within.?; ok do s = fmt.tprintf("%s within %s", s, match_string(m))
	if f.hit do s = fmt.tprintf("%s (hit-testable)", s)
	if i, ok := f.index.?; ok do s = fmt.tprintf("%s [%d]", s, i)
	return s
}
