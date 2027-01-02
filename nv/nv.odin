package nv

// Shared public API. Platform backends: *_macos.odin (`#+build darwin:default`) / *_ios.odin
// (`#+build darwin:ios`: the device and the simulator), with what they share in appkit.odin and
// cg.odin (`#+build darwin`), *_android.odin (`#+build linux:android`), *_linux.odin
// (`#+build linux:default`, GTK4), *_windows.odin (`#+build windows`, Win32) and *_web.odin
// (`#+build js`: the DOM, through nv/web/nv.js; web.odin). The core reaches
// them through g_backend (backend.odin), except the draw procs, which it calls directly.
//
// Widgets: a scrolling list (`list_create`), a text label (`label_create`), a text input
// (`input_create`), a push button (`button_create`), a custom-drawn canvas (`canvas_create`), an
// image (`image_create`), a circular progress indicator (`progress_create`), Flutter-style Row / Column stacks (`row_create`, `column_create`,
// `flex_create`), a Stack that layers its children (`stack_create`), a Container (`container_create`): a box with margin, border, background,
// rounded corners and padding around one child, and a Layout (`layout_create`), Flutter's LayoutBuilder: it tells the app its size.
// Images are decoded into a Bitmap from bytes, a file or a URL (`bitmap_from_bytes`,
// `bitmap_from_file`, `bitmap_fetch`), which the canvas can draw too (`draw_image`). Pages stack
// with `push` / `pop`; `run` shows the root page. A page's bar carries its title, a back button,
// its `actions`, a leading and a trailing view (`page_set_title`, `page_set_actions`, `page_set_bar_leading`, `page_set_bar_trailing`), and
// can be hidden (`page_set_bar_hidden`); `set_back_handler` sees the user's back first. A dialog (`dialog_show`,
// `dialog_close`) is a card drawn over the page inside the window, modal or not. A page's body can
// be a Flutter-style Scaffold (`scaffold_create`, scaffold.odin): bottom tabs, a floating action
// button, SnackBars (`scaffold_show_snackbar`) and a drawer opened from the bar. A Font loaded
// from bytes or an asset file (`font_from_bytes`, `font_from_file`) can replace the system font in
// labels, inputs, buttons and canvas text. A worker thread hands its results back to the main
// thread with `post_main`. The user picks a file to read or a place to save one with `file_open` /
// `file_save`. A test harness reads and drives the screen through `automation_snapshot`,
// `automation_tap` and the rest once `automation_enable` was called (at the end of this file).
//
// Every widget follows one shape: `X :: struct` describes it, `x_create(X) -> ^X_Handle` makes it,
// `view(h)` is the view to embed, `x_set_y(h, ..)` changes it. Row / Column / Stack return a plain
// View: their children are fixed at creation, like Flutter. Callbacks take `user` first.

import "base:builtin"
import "base:runtime"
import fmt "fmt" // nv/fmt and nv/log: core:fmt and core:log natively, smaller on the web
import log "log"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:time"

// Opaque native view: NSView* on macOS, UIView* on iOS, global jobject on Android, GtkWidget* on Linux,
// HWND on Windows, an element id (nv.js's table) on the web.
View :: distinct rawptr

// A widget's view, to embed in a Row / Column / Stack / Container / Dialog / Scaffold.
view :: proc{list_view, label_view, input_view, button_view, toggle_view, select_view, slider_view, segmented_view, canvas_view, canvas_list_view, view_list_view, image_view, native_view, progress_view, container_view, layout_view, scroll_view, stack_view, scaffold_view, flex_view, widget_view}

// A widget, page or dialog, as the app holds it: an index into a table and the generation it was made
// in, so a handle kept past its page or dialog is told apart from whatever took its slot. Every proc
// given a dead or zero handle (`{}`) does nothing; getters return zero values, `view` nil.
Handle :: struct($T: typeid) {
	index, gen: u32,
}

// Any widget's handle, for widgets of different kinds in one collection: `widget(h)` makes one, and
// it goes wherever a widget handle does (`view`, `view_set_hidden`, the bar setters, `stack_place`,
// `view_set_auto`). It dies with its widget; a dead handle gives the zero Widget.
Widget :: Handle(Any_Widget)

@(private) Any_Widget :: struct {}

widget :: proc(handle: Handle($T), loc := #caller_location) -> Widget {
	v := view_of(handle, "widget", loc)
	if v == nil do return {}
	g_slots[handle.index].view = v // a widget's view is fixed at creation
	return {handle.index, handle.gen}
}

@(private)
widget_view :: proc(handle: Widget, loc := #caller_location) -> View {
	if _, ok := handle_get(handle, "view", loc); !ok do return nil
	return g_slots[handle.index].view
}

Item :: struct {
	title:    string,
	subtitle: string,
}

List :: struct {
	count:      proc(user: rawptr) -> int,
	item:       proc(user: rawptr, index: int) -> Item,
	on_select:   proc(user: rawptr, index: int), // optional
	item_height: f64, // points / dp; 44 when 0
	user:        rawptr,
	title_style:    Text_Style, // over the platform's row fonts (the theme's styles don't apply: rows have a fixed height)
	subtitle_style: Text_Style,
}

List_Handle :: Handle(List_State)

@(private) List_State :: struct {
	slot: Slot_Id,
	list:          List,
	scope:         ^Scope,
	count:         int, // what list.count said last: a detached list keeps showing that many rows
	ctx:           runtime.Context,
	root:          View,   // view embedded by the app
	table:         rawptr, // NSTableView* / UITableView* / ListView / GtkListView* / SysListView32 HWND
	data_source:   rawptr,
	cells_created: int,    // debug: proves reuse (always 0 on Windows: the virtual ListView has no row objects)
}

// Temp memory belongs to the callback in progress and is freed when the outermost one returns,
// after the scopes retired meanwhile (see Scope) were destroyed.
// Callbacks nest: an on_click that calls input_set_text, list_reload or push can trigger a change
// notification, a row callback or a page build, and a Win32 layout re-enters the procs of nested
// views. An inner callback that freed would wipe strings the outer one (and the app) still holds.
// So every entry from the platform into Odin code that allocates or calls the app (`build`,
// `on_pop`, the system back handlers) is bracketed by these, and procs the app calls never free.
@(private) g_callback_depth: int

@(private)
callback_enter :: proc "contextless" () {
	g_callback_depth += 1
}

@(private)
callback_exit :: proc() {
	if g_callback_depth == 1 && g_layout_dirty do layout_flush() // still inside: on_layout nests
	g_callback_depth -= 1
	if g_callback_depth > 0 do return
	scope_flush_retired()
	free_all(context.temp_allocator)
}

// One screen of the navigation stack. `build` runs when the page is pushed and gets the page's
// handle; `on_pop` runs after the page left the stack, so the app can free its own data (it is
// the last call the page's handle is valid for). The widgets created while the page was on top
// belong to it, and their handles stay valid through `on_pop`: nv frees them, with their native
// views, once the page's views are gone. `actions` are the trailing buttons of the page's bar
// (Flutter's AppBar.actions). Dialogs shown while the page is on top belong to it: they hide under
// a pushed page and close when the page pops. `on_covered` tells the page it went under a pushed
// page (true, once that page is shown) and came back on top after a pop (false), the system's
// back included; not on the first show, and never for the page that pops.
Page :: struct {
	title:      string, // copied
	build:      Build_Proc,
	user:       rawptr,
	on_pop:     proc(user: rawptr), // optional
	actions:    []Action,           // copied
	on_covered: proc(user: rawptr, covered: bool), // optional
}

Build_Proc :: proc(user: rawptr, page: Page_Handle) -> View

// System icons every platform has (SF Symbols / android.R.drawable / GTK icon names / Segoe MDL2
// Assets). A platform without a given icon shows the action's title as text instead.
Icon :: enum { None, Add, Edit, Delete, Search, Share, Settings, Refresh, Done, Info, More, Close, Menu, Home, Star, Person, Hub, Person_Add, Shield, Calendar, Verified, Download, Help, Copy, Upload, Save, Swap, Lock_Reset }

// Material's menu icon (Apache 2.0) on a 24-unit grid: Android draws it, having no hamburger
// drawable (nv.js has the same path).
@(private) MATERIAL_DONE_PATH :: "M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z"
@(private) MATERIAL_MENU_PATH :: "M3 18h18v-2H3v2zm0-5h18v-2H3v2zm0-7v2h18V6H3z"

// Material's search icon (Apache 2.0): Android draws it, its system magnifier being Holo's.
@(private) MATERIAL_SEARCH_PATH :: "M15.5 14h-.79l-.28-.27A6.47 6.47 0 0 0 16 9.5 6.5 6.5 0 1 0 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z"

// Material's hub icon (Apache 2.0) on a 24-unit grid, for the backends that draw it themselves
// (GTK bundles it, Android draws it; nv.js has the same path).
@(private) MATERIAL_HUB_PATH :: "M8.4 18.2c.38.5.6 1.12.6 1.8 0 1.66-1.34 3-3 3s-3-1.34-3-3 1.34-3 3-3c.44 0 .85.09 1.23.26l1.41-1.77c-.92-1.03-1.29-2.39-1.09-3.69l-2.03-.68C4.98 11.95 4.06 12.5 3 12.5c-1.66 0-3-1.34-3-3s1.34-3 3-3 3 1.34 3 3c0 .07 0 .14-.01.21l2.03.68c.64-1.21 1.82-2.09 3.22-2.32V5.91C9.96 5.57 9 4.4 9 3c0-1.66 1.34-3 3-3s3 1.34 3 3c0 1.4-.96 2.57-2.25 2.91v2.16c1.4.23 2.58 1.11 3.22 2.32l2.03-.68c-.01-.07-.01-.14-.01-.21 0-1.66 1.34-3 3-3s3 1.34 3 3-1.34 3-3 3c-1.06 0-1.98-.55-2.52-1.37l-2.03.68c.2 1.29-.16 2.65-1.09 3.69l1.41 1.77c.38-.17.79-.26 1.23-.26 1.66 0 3 1.34 3 3s-1.34 3-3 3-3-1.34-3-3c0-.68.22-1.3.6-1.8l-1.41-1.77c-1.35.75-3.01.76-4.37 0L8.4 18.2z"

// Material's person_add, security, date_range, verified, download and help_outline (Apache 2.0),
// for the backends that draw them.
@(private) MATERIAL_PERSON_ADD_PATH :: "M15 12c2.21 0 4-1.79 4-4s-1.79-4-4-4-4 1.79-4 4 1.79 4 4 4zm-9-2V7H4v3H1v2h3v3h2v-3h3v-2H6zm9 4c-2.67 0-8 1.34-8 4v2h16v-2c0-2.66-5.33-4-8-4z"
@(private) MATERIAL_SHIELD_PATH :: "M12 1 3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm0 10.99h7c-.53 4.12-3.28 7.79-7 8.94V12H5V6.3l7-3.11v8.8z"
@(private) MATERIAL_CALENDAR_PATH :: "M9 11H7v2h2v-2zm4 0h-2v2h2v-2zm4 0h-2v2h2v-2zm2-7h-1V2h-2v2H8V2H6v2H5c-1.11 0-1.99.9-1.99 2L3 20a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V6c0-1.1-.9-2-2-2zm0 16H5V9h14v11z"
@(private) MATERIAL_VERIFIED_PATH :: "M23 12l-2.44-2.79.34-3.69-3.61-.82-1.89-3.2L12 2.96 8.6 1.5 6.71 4.69 3.1 5.5l.34 3.7L1 12l2.44 2.79-.34 3.7 3.61.82L8.6 22.5l3.4-1.47 3.4 1.46 1.89-3.19 3.61-.82-.34-3.69L23 12zm-12.91 4.72-3.8-3.81 1.48-1.48 2.32 2.33 5.85-5.87 1.48 1.48-7.33 7.35z"
@(private) MATERIAL_DOWNLOAD_PATH :: "M19 9h-4V3H9v6H5l7 7 7-7zM5 18v2h14v-2H5z"
@(private) MATERIAL_HELP_PATH :: "M11 18h2v-2h-2v2zm1-16C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm0 18c-4.41 0-8-3.59-8-8s3.59-8 8-8 8 3.59 8 8-3.59 8-8 8zm0-14c-2.21 0-4 1.79-4 4h2c0-1.1.9-2 2-2s2 .9 2 2c0 2-3 1.75-3 5h2c0-2.25 3-2.5 3-5 0-2.21-1.79-4-4-4z"
@(private) MATERIAL_COPY_PATH :: "M16 1H4c-1.1 0-2 .9-2 2v14h2V3h12V1zm3 4H8c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h11c1.1 0 2-.9 2-2V7c0-1.1-.9-2-2-2zm0 16H8V7h11v14z"
@(private) MATERIAL_UPLOAD_PATH :: "M9 16h6v-6h4l-7-7-7 7h4zm-4 2h14v2H5z"
@(private) MATERIAL_SAVE_PATH :: "M17 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V7l-4-4zm-5 16c-1.66 0-3-1.34-3-3s1.34-3 3-3 3 1.34 3 3-1.34 3-3 3zm3-10H5V5h10v4z"
@(private) MATERIAL_SWAP_PATH :: "M6.99 11 3 15l3.99 4v-3H14v-2H6.99v-3zM21 9l-3.99-4v3H10v2h7.01v3L21 9z"
@(private) MATERIAL_LOCK_RESET_PATH :: "M13 3c-4.97 0-9 4.03-9 9H1l4 4 4-4H6c0-3.86 3.14-7 7-7s7 3.14 7 7-3.14 7-7 7c-1.9 0-3.62-.76-4.88-1.99L6.7 18.42C8.32 20.01 10.55 21 13 21c4.97 0 9-4.03 9-9s-4.03-9-9-9zm2 8v-1c0-1.1-.9-2-2-2s-2 .9-2 2v1c-.55 0-1 .45-1 1v3c0 .55.45 1 1 1h4c.55 0 1-.45 1-1v-3c0-.55-.45-1-1-1zm-1 0h-2v-1c0-.55.45-1 1-1s1 .45 1 1v1z"

// One button in the page's bar, shown trailing in declared order. `title` is the button text when
// `icon` is None, and the tooltip / accessibility label otherwise.
Action :: struct {
	title:    string, // copied
	icon:     Icon,
	on_click: proc(user: rawptr), // optional
	user:     rawptr,
}

// The owned copy of an Action. Backends find it again from the native control (the `tag` on
// Apple, the signal data on GTK, GWLP_USERDATA on Windows, the menu item id on Android).
@(private) Action_Handle :: struct {
	action: Action, // action.title is an owned copy
	ctx:    runtime.Context,
}

// A page on the stack, valid from `run` / `push` until its `on_pop` returned. Its widgets live in
// its `scope`, which outlives the handle: the backend retires it once the popped page's views are
// gone (`_nav_release`).
Page_Handle :: Handle(Page_State)

@(private) Page_State :: struct {
	slot: Slot_Id,
	page:    Page,                    // page.title is an owned copy; page.actions is not used past push
	root:    View,                    // owned; nil while `build` runs and once released
	actions: [dynamic]^Action_Handle, // owned; freed by nav_actions_free
	native:  rawptr,                  // backend per-page object: the UIViewController on iOS, the page's host elsewhere but macOS
	scope:   ^Scope,                  // the page's widgets; handed to the backend by _nav_release
	scaffold: ^Scaffold_State,       // set by scaffold_create during `build`, nil without one
	bar_leading: View,                // page_set_bar_leading's view, nil for none
	bar_trailing: View,               // page_set_bar_trailing's view, nil for none
	bar_hidden: bool,                 // page_set_bar_hidden
	covered: bool,                    // a page was pushed over it (on_covered(true) was the last)
	size:    [2]f64,                  // the root's (nav_layout_notify); {} before the first
}

// What of a shown page's bar changed (_nav_chrome_changed): the title, the actions, the leading /
// trailing view, bar_hidden, or whether the menu button shows (nav_shows_menu).
@(private) Chrome_Part :: enum u8 {Title, Actions, Leading, Trailing, Bar_Hidden, Menu}
@(private) Chrome_Parts :: bit_set[Chrome_Part; u8]

// The page stack: g_nav[0] is the root page from `run`, the depth is len(g_nav) - 1. Backends
// implement _run (start the platform; once views can exist, inside _run or from a later platform
// callback such as Android's first onCreate, call theme_start and then nav_show_root, bracketed;
// _run may return before that; iOS builds the root itself with nav_build and nav_flush_pending,
// since its navigation controller takes the root controller up front), _nav_push
// (show the new top page, already in g_nav, with its title and chrome), _nav_pop (the native
// transition back to `below`, already the top of g_nav; false if the platform refused),
// _nav_release (the page left for good: retire `h.scope` once its views are gone; the scope's
// disposers release the views, the backend only detaches them), _nav_chrome_changed (parts of a
// shown page's bar changed; it may or may not be the top page, and push / pop read them on their
// own; Menu also comes for a page whose `build` runs). They never modify g_nav; a system back (iOS swipe, Android relaunch) that
// already removed the native page calls nav_system_pop for the bookkeeping. Inside this package
// `pop` shadows the builtin, hence builtin.pop. Dialogs add _dialog_show, _dialog_close and
// _dialog_set_hidden (see Dialog).
@(private) g_nav: [dynamic]^Page_State

// A push from inside a page's `build` (a deep link from the root page, say) waits until that page
// is shown, so the pages stack in call order.
@(private) g_nav_building: int
@(private) g_nav_pending:  [dynamic]^Page_State

// Makes nv take all of its own memory from `allocator` instead of the heap: what outlives a
// callback (nv_heap), the blocks of the pages' and dialogs' arenas, downloads, timers. Call it
// before `run` and before loading fonts or bitmaps. Download threads and post_main allocate from
// other threads, so it must be thread-safe; nv frees into it as before, so an arena that ignores
// frees will do.
set_allocator :: proc(allocator: runtime.Allocator, loc := #caller_location) {
	assert(len(g_nav) == 0, "nv.set_allocator before nv.run", loc = loc)
	g_heap = allocator
}

// Opens a window showing the root page and blocks in the platform event loop; on Android it
// returns at once and the app keeps running (the first Activity builds the page). `build` runs
// once the platform is ready to create views: before `run` the app calls only `set_allocator`,
// `theme_set` / `theme_set_mode` and the font loaders for the theme's fonts (Windows starts GDI+,
// which decodes bitmaps, in `_run`). An app that kept the runtime's default logger (which drops
// everything) gets `logger()`, and one that kept its assertion_failure_proc gets nv's, which logs
// the failure with the callback it happened in (see log.odin).
run :: proc(p: Page, loc := #caller_location) {
	assert(len(g_nav) == 0, "nv.run twice", loc = loc)
	context.logger = context.logger.procedure == log.nil_logger_proc ? logger() : context.logger // not in a block: it would end there
	kept_assert := context.assertion_failure_proc == nil || context.assertion_failure_proc == runtime.default_assertion_failure_proc
	context.assertion_failure_proc = kept_assert ? log_assertion_failure : context.assertion_failure_proc
	g_main_ctx = context
	when ODIN_OS == .Windows || ODIN_PLATFORM_SUBTARGET == .Android do g_main_thread = sync.current_thread_id()
	append(&g_nav, nav_page_new(p, loc))
	g_backend.run()
}

// Builds and shows a page on top of the stack; the title is shown in the navigation bar / window
// title, and a back button (or the platform's back gesture / key) pops it. Called from `build`,
// the page is pushed once the page being built is shown. The handle stays valid until the page's
// `on_pop` returned.
push :: proc(p: Page, loc := #caller_location) -> Page_Handle {
	assert(len(g_nav) > 0, "nv.push before nv.run", loc = loc)
	g_nav_pop_root = false // a page pushed after pop_to_root stays
	h := nav_page_new(p, loc)
	tip_hide_all()
	if g_nav_building > 0 {
		append(&g_nav_pending, h)
		return handle_of(h)
	}
	append(&g_nav, h) // on the stack before the build, so a nested push queues behind it
	nav_build(h)
	nav_present(h)
	nav_flush_pending()
	return handle_of(h)
}

// Removes the top page and returns to the one below. Does nothing on the root page, or inside a
// `build` (the top page is the one being built then; a page decides against itself by pushing
// nothing and popping from a later callback). While the platform is in the middle of a transition
// and refuses (UIKit), the page goes once it finished, if it is still the top then.
pop :: proc() {
	if len(g_nav) <= 1 || g_nav_building > 0 do return
	top := builtin.pop(&g_nav)
	g_nav_popping = true
	ok := g_backend.nav_pop(top, g_nav[len(g_nav) - 1])
	g_nav_popping = false
	done_inside := g_nav_done_inside
	g_nav_done_inside = false
	if !ok {
		append(&g_nav, top) // the platform is mid-transition; the page stays for now
		g_nav_pop_waiting = top
		return
	}
	nav_finish_pop(top)
	if done_inside do nav_transition_done()
}

// Goes back as Android's Back key does, on every platform, for an app with a back button of its own
// (a game controller's): a modal dialog closes, else an open drawer, else the back handler is asked,
// else the page pops. False when there was nothing to go back from (the root page).
back :: proc() -> bool {
	callback_enter()
	defer callback_exit()
	if d := dialog_top_modal(); d != nil {
		dialog_close(handle_of(d))
	} else if s := scaffold_top_drawer(); s != nil {
		scaffold_close_drawer(handle_of(s))
	} else if !back_handled() {
		if len(g_nav) <= 1 do return false
		pop()
	}
	return true
}

// Pops every page above the root, top first, each as `pop` does (Navigator.popUntil(isFirst)).
// Does nothing inside a `build`. A pop the platform refuses mid-transition (UIKit) and the ones
// under it go once it finished; a `push` meanwhile ends it, so the pushed page stays.
pop_to_root :: proc() {
	if g_nav_building > 0 do return
	g_nav_pop_root = true
	nav_pop_root_step()
}

// The top page a refused pop is for (nil for none); nav_finish_pop clears it when the page goes
// otherwise, so a freed handle is never compared.
@(private) g_nav_pop_waiting: ^Page_State

// A pop_to_root not finished yet (a pop was refused).
@(private) g_nav_pop_root: bool

// Inside the backend's nav_pop, which can report a transition done (UIKit ends a swipe there): that
// report waits until the pop finished, so its page goes before another does.
@(private) g_nav_popping, g_nav_done_inside: bool

// pop_to_root's pops until the root, or one is refused, or an on_pop pushed. Ends on a pop that
// changed nothing, not on g_nav_pop_waiting, which a swipe cancelled without a didShow leaves set.
@(private)
nav_pop_root_step :: proc() {
	for g_nav_pop_root && len(g_nav) > 1 {
		n := len(g_nav)
		pop()
		if len(g_nav) >= n do break
	}
	if len(g_nav) <= 1 do g_nav_pop_root = false
}

// Called by the backends when a push or pop transition finished: a pop the platform refused
// meanwhile runs now, then the rest of a pop_to_root.
@(private)
nav_transition_done :: proc() {
	if g_nav_popping {
		g_nav_done_inside = true
		return
	}
	e := g_nav_pop_waiting
	g_nav_pop_waiting = nil
	waited := e != nil && len(g_nav) > 1 && g_nav[len(g_nav) - 1] == e
	if !waited && !g_nav_pop_root do return
	callback_enter()
	defer callback_exit()
	if waited do pop()
	if g_nav_pop_root do nav_pop_root_step()
}

// Runs `fn(user)` on the main thread from the event loop, soon, in post order; callable from any
// thread, so a worker hands its result back this way. `fn` runs inside a callback bracket like
// every other callback (its temp memory is freed after it), with the context `run` was called
// with: the poster's temp allocator belongs to its own thread. `user` stays the app's: nv neither
// copies nor frees it. Called after `run` only.
post_main :: proc(fn: proc(user: rawptr), user: rawptr) {
	post_main_as(fn, user, "post_main")
}

// post_main with the frame's noun: "" for nv's own.
@(private)
post_main_as :: proc(fn: proc(user: rawptr), user: rawptr, noun: string) {
	assert(g_main_ctx.allocator.procedure != nil, "nv.post_main before nv.run")
	t := new(Timer, nv_heap())
	t^ = {fn = fn, user = user, ctx = g_main_ctx, noun = noun}
	g_backend.post_timer(t)
}

// post_main after `ms`, on the backend's main-thread timer (no thread of the caller's). Callable
// from any thread after `run`.
post_after :: proc(ms: int, fn: proc(user: rawptr), user: rawptr) {
	post_after_as(ms, fn, user, "post_after")
}

// post_after with the frame's noun: "" for nv's own.
@(private)
post_after_as :: proc(ms: int, fn: proc(user: rawptr), user: rawptr, noun: string) {
	assert(g_main_ctx.allocator.procedure != nil, "nv.post_after before nv.run")
	t := new(Timer, nv_heap())
	t^ = {fn = fn, user = user, ctx = g_main_ctx, noun = noun}
	when ODIN_OS == .Windows || ODIN_PLATFORM_SUBTARGET == .Android {
		// SetTimer and the JNI timer want the main thread: started from there (at once when on it).
		if sync.current_thread_id() == g_main_thread {
			g_backend.post_delayed(ms, t)
			return
		}
		d := new(Post_After, nv_heap())
		d^ = {ms, t}
		hop := new(Timer, nv_heap())
		hop^ = {fn = post_after_start, user = d, ctx = g_main_ctx}
		g_backend.post_timer(hop)
	} else {
		g_backend.post_delayed(ms, t)
	}
}

// Runs `fn(user)` as post_main does once this app holds the lock `name`, until lock_release(name).
// On the web no other tab of the site holds it meanwhile (navigator.locks; at once without it);
// elsewhere the app runs once and gets it at once. One holder a name: acquire it again after the
// release only.
lock_acquire :: proc(name: string, fn: proc(user: rawptr), user: rawptr) {
	when ODIN_OS == .JS {
		assert(g_main_ctx.allocator.procedure != nil, "nv.lock_acquire before nv.run")
		t := new(Timer, nv_heap())
		t^ = {fn = fn, user = user, ctx = g_main_ctx, noun = "lock_acquire"}
		js_lock(name, t)
	} else {
		post_main_as(fn, user, "lock_acquire")
	}
}

lock_release :: proc(name: string) {
	when ODIN_OS == .JS do js_unlock(name)
}

@(private) Post_After :: struct {
	ms: int,
	t:  ^Timer,
}

@(private)
post_after_start :: proc(user: rawptr) {
	d := (^Post_After)(user)
	g_backend.post_delayed(d.ms, d.t)
	free(d, nv_heap())
}

// The context `run` was called with, on the main thread; post_main's callbacks run with it.
@(private) g_main_ctx: runtime.Context
@(private) g_main_thread: int // run's thread, where post_after starts its timer without a hop
_ :: sync // only Windows and Android use it

// The title shown in the page's bar; "" for a dead handle. Valid until the next page_set_title or
// the pop: clone it to keep it.
page_title :: proc(handle: Page_Handle, loc := #caller_location) -> string {
	h, ok := handle_get(handle, "page_title", loc)
	return ok ? h.page.title : ""
}

// Replaces the title shown in the page's bar; `title` is copied.
page_set_title :: proc(handle: Page_Handle, title: string, loc := #caller_location) {
	h, ok := handle_get(handle, "page_set_title", loc)
	if !ok do return
	old := h.page.title
	h.page.title = strings.clone(title)
	delete(old)
	if h.root != nil do g_backend.nav_chrome_changed(h, {.Title}) // nil while `build` runs: the _nav_push that follows shows it
}

// The main window's caption on Windows, kept whatever page shows (by default it follows the top
// page's title). The other backends' title bars show the page's bar title and ignore it. Copied;
// callable before `run`.
set_window_title :: proc(title: string) {
	delete(g_window_title)
	g_window_title = strings.clone(title)
	when ODIN_OS == .Windows do _set_window_title(title)
}

@(private) g_window_title: string

// Replaces the page's actions. Frees the old ones, including the one whose `on_click` may be
// making this call. The same actions again change nothing: a rebuilt bar loses a click in progress.
page_set_actions :: proc(handle: Page_Handle, actions: []Action, loc := #caller_location) {
	h, ok := handle_get(handle, "page_set_actions", loc)
	if !ok do return
	if nav_actions_same(h, actions) do return
	nav_actions_assign(h, actions)
	if h.root != nil do g_backend.nav_chrome_changed(h, {.Actions})
}

// Puts a widget in the page's bar right after the back / menu button; the zero handle, or
// `page_set_bar_leading(page)`, removes it: the leading cluster of a Flutter AppBar's title.
// Settable any time; the bar shows the top page's. The widget is built in this page's scope (another
// page's or a dialog's changes nothing) and embedded nowhere else; it lives until the page is gone, so a page can switch between widgets it
// built once and none. A dead widget changes nothing. It keeps its natural size, centred vertically; a
// bar lower than that gives it the bar's height (macOS's title bar: about 24 points). The title stays
// centred over the whole bar and moves aside only as far as the leading view and the actions need.
page_set_bar_leading :: proc{page_set_bar_leading_view, page_clear_bar_leading}

@(private)
page_set_bar_leading_view :: proc(handle: Page_Handle, widget: Handle($T), loc := #caller_location) {
	if v, ok := bar_view(handle, widget, "page_set_bar_leading", loc); ok do page_bar_leading(handle, v, loc)
}

@(private)
page_clear_bar_leading :: proc(handle: Page_Handle, loc := #caller_location) {
	page_bar_leading(handle, nil, loc)
}

@(private)
page_bar_leading :: proc(handle: Page_Handle, view: View, loc: runtime.Source_Code_Location) {
	h, ok := handle_get(handle, "page_set_bar_leading", loc)
	if !ok do return
	h.bar_leading = view
	g_layout_dirty = true // the core sizes the bar's views
	if h.root != nil do g_backend.nav_chrome_changed(h, {.Leading}) // nil while `build` runs: the _nav_push that follows shows it
}

// Puts a widget at the bar's right end, before the actions; the zero handle, or
// `page_set_bar_trailing(page)`, removes it: what a Flutter AppBar's actions hold besides icon
// buttons (status markers, say). The same rules as page_set_bar_leading:
// settable any time, the bar shows the top page's, built in this page's scope and embedded nowhere
// else, its natural size, centred vertically, at most the bar's height.
page_set_bar_trailing :: proc{page_set_bar_trailing_view, page_clear_bar_trailing}

@(private)
page_set_bar_trailing_view :: proc(handle: Page_Handle, widget: Handle($T), loc := #caller_location) {
	if v, ok := bar_view(handle, widget, "page_set_bar_trailing", loc); ok do page_bar_trailing(handle, v, loc)
}

// The view a bar setter puts in `page`'s bar: nil for the zero handle (removes it); not ok for a dead
// widget or one of another page's or a dialog's scope, which would leave the bar a freed view.
@(private)
bar_view :: proc(page: Page_Handle, widget: Handle($T), name: string, loc: runtime.Source_Code_Location) -> (View, bool) {
	if widget == {} do return nil, true
	v := view_of(widget, name, loc)
	if v == nil do return nil, false
	p := state(page)
	if p == nil do return v, true // the page setter notes the dead page
	s := g_slots[widget.index].scope
	if s != nil && s == p.scope && !s.detached do return v, true
	if ODIN_DEBUG do log.warnf("nv.%s got a widget that is not the page's own", name, location = loc)
	return nil, false
}

@(private)
page_clear_bar_trailing :: proc(handle: Page_Handle, loc := #caller_location) {
	page_bar_trailing(handle, nil, loc)
}

@(private)
page_bar_trailing :: proc(handle: Page_Handle, view: View, loc: runtime.Source_Code_Location) {
	h, ok := handle_get(handle, "page_set_bar_trailing", loc)
	if !ok do return
	h.bar_trailing = view
	g_layout_dirty = true
	if h.root != nil do g_backend.nav_chrome_changed(h, {.Trailing})
}

// Hides the page's bar (title, back / menu button, leading and trailing views, actions) and gives
// its room to the body, as a Flutter Scaffold whose appBar is null; false shows it again. Settable
// any time; the bar shows the top page's state. macOS keeps the window's title bar (its title and
// nv's accessories go), GTK the header bar while it is the window's titlebar (emptied: the window's
// buttons stay); in fullscreen or a kiosk, where it sits atop the content, it goes.
page_set_bar_hidden :: proc(handle: Page_Handle, hidden: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "page_set_bar_hidden", loc)
	if !ok do return
	if h.bar_hidden == hidden do return
	h.bar_hidden = hidden
	g_layout_dirty = true // its views are laid out only while it shows
	if h.root != nil do g_backend.nav_chrome_changed(h, {.Bar_Hidden})
}

// Asked first when the user goes back: Android's Back key or gesture and the ActionBar's up arrow,
// the bar's back button, iOS's swipe, the browser's Back. An open modal dialog or drawer still takes
// it first. True: the app handled it, so nothing pops (on Android's root page the Activity stays).
// Asked for `back()`, not for `pop()`. nil clears it.
set_back_handler :: proc(handler: proc(user: rawptr) -> bool, user: rawptr) {
	g_back = {handler, user}
}

@(private) g_back: struct {
	handler: proc(user: rawptr) -> bool,
	user:    rawptr,
}

// The back handler's answer (false without one).
@(private)
back_handled :: proc() -> bool {
	if g_back.handler == nil do return false
	callback_enter()
	defer callback_exit()
	callback_in_other("back handler", "")
	return g_back.handler(g_back.user)
}

@(private)
nav_page_new :: proc(p: Page, loc: runtime.Source_Code_Location) -> ^Page_State {
	h := new(Page_State)
	h.page = p
	h.slot = handle_make(h, Page_State, loc)
	h.scope = scope_new()
	h.page.title = strings.clone(p.title)
	h.page.actions = nil // the app's slice; not kept
	nav_actions_assign(h, p.actions)
	return h
}

@(private)
nav_build :: proc(h: ^Page_State) {
	callback_enter()
	defer callback_exit()
	g_nav_building += 1
	callback_in(h.slot, "build")
	h.root = h.page.build(h.page.user, handle_of(h))
	g_nav_building -= 1
}

// Builds and shows the root page; every backend calls this once views can exist, bracketed.
@(private)
nav_show_root :: proc() {
	nav_build(g_nav[0])
	nav_present(g_nav[0])
	nav_flush_pending()
}

// A new Activity in the same process (Android: a night mode flip, the launcher after Back on the
// root): pushed pages pop, the root's dialogs close and its widgets go with its old scope; the
// root keeps its handle and gets a new scope, for nav_show_root to build it again. Bracketed.
@(private)
nav_relaunch_root :: proc() {
	for len(g_nav) > 1 do nav_system_pop() // pushed pages are gone with the old Activity
	root := g_nav[0]
	dialog_close_page(root) // and so are the root's dialogs
	scope_retire(root.scope) // the old root's widgets, once the callback returns
	nav_detach_scaffold(root) // its scaffold dies with them; the rebuild makes a new one
	root.scope = scope_new()
	root.root = nil // nil means "building" to page_set_*
	root.native = nil // its host too (the old one went with the scope)
	root.bar_leading, root.bar_trailing = nil, nil // old views: the rebuild sets them again
	theme_notify() // a night mode change recreates the Activity
}

// Shows a built page that is already the top of g_nav: the dialogs of the page below hide under
// it, and the dialogs its own `build` showed appear over it.
@(private)
nav_present :: proc(h: ^Page_State) {
	below := len(g_nav) > 1 ? g_nav[len(g_nav) - 2] : nil
	if below != nil do dialog_set_page_hidden(below, true)
	g_backend.nav_push(h)
	dialog_flush_pending()
	if below != nil && !below.covered do nav_covered_notify(below, true)
}

// Tells a page it went under another page or came back on top; `covered` tracks it, so a page
// hears each change once.
@(private)
nav_covered_notify :: proc(e: ^Page_State, covered: bool) {
	e.covered = covered
	if e.page.on_covered == nil do return
	callback_enter()
	defer callback_exit()
	callback_in(e.slot, "on_covered")
	e.page.on_covered(e.page.user, covered)
}

// Also flushes the dialogs of a root page shown without nav_present (iOS builds the root page
// itself, since the navigation controller wants its root controller up front).
@(private)
nav_flush_pending :: proc() {
	dialog_flush_pending()
	for len(g_nav_pending) > 0 {
		h := g_nav_pending[0]
		ordered_remove(&g_nav_pending, 0)
		append(&g_nav, h)
		nav_build(h)
		nav_present(h)
	}
}

// Bookkeeping for a pop the platform already performed.
@(private)
nav_system_pop :: proc() {
	if len(g_nav) <= 1 do return
	top := builtin.pop(&g_nav)
	nav_finish_pop(top)
}

// The same for a page the platform names: iOS pops by controller, and a push queued behind the
// pop may already sit above it in g_nav.
@(private)
nav_system_pop_page :: proc(e: ^Page_State) {
	for p, i in g_nav[1:] do if p == e {
		ordered_remove(&g_nav, i + 1)
		nav_finish_pop(e)
		return
	}
}

// The page's dialogs close first (their on_close still sees a live page), and the dialogs of the
// page below come back.
@(private)
nav_finish_pop :: proc(top: ^Page_State) {
	tip_hide_all()
	dialog_close_page(top)
	file_detach_page(top)
	if top.scope != nil do top.scope.detached = true // the app frees in on_pop; the views may still show
	if g_nav_pop_waiting == top do g_nav_pop_waiting = nil
	g_backend.nav_release(top) // retires top.scope now or later: the widget handles stay valid through on_pop
	top.root, top.native, top.scope = nil, nil, nil // a page_set_* from on_pop has nothing to show
	nav_detach_scaffold(top)
	g_layout_dirty = true // the page below is on top again: laid out afresh
	if top.page.on_pop != nil {
		callback_enter()
		defer callback_exit()
		callback_in(top.slot, "on_pop")
		top.page.on_pop(top.page.user)
	}
	nav_actions_free(top)
	delete(top.page.title)
	slot_release(top.slot.index)
	free(top)
	now := g_nav[len(g_nav) - 1]
	dialog_set_page_hidden(now, false)
	if now.covered do nav_covered_notify(now, false) // not when a page popped from under the top (iOS)
}

// The page's scaffold dies with its scope, which may outlive the page's views (and the handle):
// called wherever a page gives up its scope, so nothing reads the scaffold through the page later.
@(private)
nav_detach_scaffold :: proc "contextless" (e: ^Page_State) {
	e.scaffold = nil
}

@(private)
nav_actions_assign :: proc(h: ^Page_State, actions: []Action) {
	nav_actions_free(h)
	for a in actions {
		ah := new(Action_Handle)
		ah.action = a
		ah.action.title = strings.clone(a.title)
		ah.ctx = context
		append(&h.actions, ah)
	}
}

@(private)
nav_actions_same :: proc(h: ^Page_State, actions: []Action) -> bool {
	if len(h.actions) != len(actions) do return false
	for a, i in actions {
		b := h.actions[i].action
		if a.title != b.title || a.icon != b.icon || a.on_click != b.on_click || a.user != b.user do return false
	}
	return true
}

@(private)
nav_actions_free :: proc(h: ^Page_State) {
	for ah in h.actions {
		delete(ah.action.title)
		free(ah)
	}
	delete(h.actions)
	h.actions = nil
}

// Called by the backends when the bar's back button was clicked (macOS, GTK, Windows, iOS, the
// web's Back): `back()`, but ignored while a modal dialog is up, since the bar sits outside the
// scrim on macOS and GTK.
@(private)
nav_back_notify :: proc() {
	if dialog_top_modal() == nil do back()
}

// Called by the backends when an action was clicked. The callback may replace the page's actions
// or pop the page, which frees `h`, so nothing is read from it afterwards. Ignored while a modal
// dialog is up, like nav_back_notify.
@(private)
action_notify :: proc(h: ^Action_Handle) {
	cb, user := h.action.on_click, h.action.user
	if cb == nil || dialog_top_modal() != nil do return
	callback_enter()
	defer callback_exit()
	callback_in_other("action", "on_click", h.action.title)
	cb(user)
}

// What the backends ask of a list's owner, always through these: a detached list (see Scope)
// keeps its last count, shows empty rows and reports no selection.
@(private)
list_count :: proc(h: ^List_State) -> int {
	if scope_live(h.scope) {
		callback_in(h.slot, "count")
		h.count = h.list.count(h.list.user)
	}
	return h.count
}

@(private)
list_item :: proc(h: ^List_State, row: int) -> Item {
	if !scope_live(h.scope) do return {}
	callback_in(h.slot, "item")
	return h.list.item(h.list.user, row)
}

@(private)
list_select :: proc(h: ^List_State, row: int) {
	if h.list.on_select == nil || !scope_live(h.scope) do return
	callback_in(h.slot, "on_select")
	h.list.on_select(h.list.user, row)
}

list_create :: proc(l: List, loc := #caller_location) -> List_Handle {
	h := handle_new(List_State, loc)
	h.list = l
	h.list.title_style, h.list.subtitle_style = text_style_unspaced(l.title_style), text_style_unspaced(l.subtitle_style)
	if h.list.item_height <= 0 do h.list.item_height = 44
	h.ctx = context
	g_backend.list_init(h)
	node_new(h.root, Node_Leaf{}) // no natural size
	return handle_of(h)
}

@(private)
list_view :: proc(handle: List_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

list_reload :: proc(handle: List_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "list_reload", loc)
	if !ok do return
	g_backend.list_reload(h)
}

// Debug: the row views the list made so far, which shows they are reused (0 on Windows, whose
// virtual ListView has none, and on GTK 3).
list_cells_created :: proc(handle: List_Handle, loc := #caller_location) -> int {
	h, ok := handle_get(handle, "list_cells_created", loc)
	if !ok do return 0
	return h.cells_created
}

// Main axis of a Row / Column. The values match GtkOrientation, NSUserInterfaceLayoutOrientation,
// UILayoutConstraintAxis and LinearLayout.HORIZONTAL / VERTICAL, so backends cast directly. Windows
// lays out by hand and uses the value as the main-axis index (x = 0, y = 1).
Axis :: enum { Horizontal, Vertical }

// One child of a Row / Column. `flex` 0 keeps the natural size; `flex` > 0 shares the space left
// on the main axis in proportion to the other flex children (Flutter's Expanded). The cross axis
// always stretches. Weights other than 1 are exact on Apple, Android and Windows; GTK shares equally.
Flex_Child :: struct {
	view: View,
	flex: int,
}

Flex :: struct {
	axis:     Axis,
	spacing:  f64, // points / dp between children
	children: []Flex_Child,
}

// Children are fixed at creation, like Flutter. Every view lives until the page (or dialog) that
// created it is gone.
flex_create :: proc(f: Flex, loc := #caller_location) -> Flex_Handle {
	h := handle_new(Flex_State, loc)
	h.root = g_backend.flex_create(f)
	children := make([]Node_Child, len(f.children), scope_allocator(scope_current()))
	for c, i in f.children do children[i] = {node_of(c.view), c.flex}
	node_new(h.root, Node_Flex{f.axis, f.spacing, children})
	return handle_of(h)
}

row_create :: proc(children: []Flex_Child, spacing: f64 = 0, loc := #caller_location) -> Flex_Handle {
	return flex_create({axis = .Horizontal, spacing = spacing, children = children}, loc)
}

column_create :: proc(children: []Flex_Child, spacing: f64 = 0, loc := #caller_location) -> Flex_Handle {
	return flex_create({axis = .Vertical, spacing = spacing, children = children}, loc)
}

Flex_Handle :: Handle(Flex_State)

@(private) Flex_State :: struct {
	slot: Slot_Id,
	root: View, // embedded by the app
}

@(private)
flex_view :: proc(handle: Flex_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// The view of any widget handle (one `view` takes), nil when it is dead; `name` is the public proc
// a debug build names.
@(private)
view_of :: proc(handle: Handle($T), name: string, loc: runtime.Source_Code_Location) -> View {
	if _, ok := handle_get(handle, name, loc); !ok do return nil
	return view(handle)
}

// Where a Stack child sits on each axis: at the start (left / top), centered, at the end, or
// stretched between the margins.
Align :: enum { Start, Center, End, Fill }

// One child of a Stack: Flutter's Align and Positioned in one. The zero value sits top-left at its
// natural size (Flutter's default topStart). `margin` is the distance from the stack's edges on the
// aligned sides (Positioned's left / top / right / bottom; ignored when centered); `width` /
// `height` fix the child's size (0 = natural; ignored on a Fill axis).
Stack_Child :: struct {
	view:          View,
	h, v:          Align,
	margin:        Insets,
	width, height: f64,
}

// Flutter's Stack: the children are layered in order, the last on top, and the topmost child under
// the pointer takes it (a plain label too, as in Flutter; an iOS label and a Windows Static, which
// answers HTTRANSPARENT, let the pointer through). The
// stack's natural size is the largest child's, margins included; a Row / Column stretches it like
// any child. Children are fixed at creation, like Row / Column; `stack_place` moves or resizes one.
stack_create :: proc(children: []Stack_Child, loc := #caller_location) -> Stack_Handle {
	h := handle_new(Stack_State, loc)
	h.overlay = overlay_new(view(container_create({}))) // the base sizes nothing
	h.children = make([]View, len(children), scope_allocator(scope_current()))
	for c, i in children {
		assert(c.view != nil, "nv.stack_create: a child is a view", loc = loc)
		h.children[i] = c.view
		overlay_put(h.overlay, c.view, stack_overlay_place(c), true)
	}
	h.root = h.overlay.root
	return handle_of(h)
}

Stack_Handle :: Handle(Stack_State)

@(private) Stack_State :: struct {
	slot: Slot_Id,
	root:     View,   // embedded by the app
	children: []View, // in order (the scope's arena)
	overlay:  ^Overlay_Handle,
}

@(private)
stack_view :: proc(handle: Stack_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Gives `child`, the handle of one of the stack's children, a new place and size (`place.view` is
// ignored); its paint order stays.
stack_place :: proc(handle: Stack_Handle, child: Handle($T), place: Stack_Child, loc := #caller_location) {
	h, ok := handle_get(handle, "stack_place", loc)
	if !ok do return
	v := view_of(child, "stack_place", loc)
	if v == nil do return
	_, found := slice.linear_search(h.children, v)
	assert(found, "nv.stack_place: a child of this stack", loc = loc)
	overlay_put(h.overlay, v, stack_overlay_place(place), false)
}

@(private)
stack_overlay_place :: proc "contextless" (c: Stack_Child) -> Overlay_Place {
	m := c.margin // a centered axis ignores its margins on every backend
	if c.h == .Center do m.left, m.right = 0, 0
	if c.v == .Center do m.top, m.bottom = 0, 0
	return {h = c.h, v = c.v, margin = m, width = c.width, height = c.height, sizes = true}
}

// Hides or shows any widget (Flutter's Visibility / Offstage). A hidden child of a Row / Column
// takes no space, so a layout can swap between alternatives built once: Row / Column children are
// fixed at creation. Views start shown.
view_set_hidden :: proc(handle: Handle($T), hidden: bool, loc := #caller_location) {
	v := view_of(handle, "view_set_hidden", loc)
	if v == nil do return
	if hidden do tip_hover_reset() // it may have been over the view
	view_hide(v, hidden)
}

// Per-side distances in points / dp (Flutter's EdgeInsets).
Insets :: struct {
	left, top, right, bottom: f64,
}

insets_all :: proc(v: f64) -> Insets {
	return {v, v, v, v}
}

insets_symmetric :: proc(horizontal, vertical: f64) -> Insets {
	return {horizontal, vertical, horizontal, vertical}
}

// Flutter's Container: `margin` outside, then a `border_width` border in `border_color` and the
// `color` background, both rounded by `radius`, then `padding`, then `child` filling what is left.
// `width` / `height` are the natural size including the padding and the border but not the margin;
// 0 takes it from the child. Like Image, the cross axis of a Row / Column still stretches and a
// flex > 0 child ignores them on the main axis. GTK treats them as a minimum. A negative margin
// or padding side counts as 0. With `on_tap` it is Flutter's InkWell: a press tints the border
// box with `ink`, and a tap anywhere in it calls on_tap, unless a control inside (a button, a
// field, a canvas) takes it.
Container :: struct {
	child:        View,  // optional; the container owns it
	padding:      Insets,
	margin:       Insets,
	color:        Color, // background; alpha 0 = none
	border_color: Color, // drawn when border_width > 0
	border_width: f64,
	radius:       f64,
	width:        f64,
	height:       f64,
	min_width:    f64, // BoxConstraints' minWidth: the natural width at least this, when `width` is 0
	min_height:   f64,
	on_tap:       proc(user: rawptr), // optional; set at creation
	user:         rawptr,
	ink:          Color, // the pressed tint over `color`; alpha 0 = the theme's text colour at 12 %
}

Container_Handle :: Handle(Container_State)

@(private) Container_State :: struct {
	slot: Slot_Id,
	container: Container,
	scope:      ^Scope,
	pressed:    bool,
	press_live: bool, // GTK: a press began and has not ended or been cancelled
	ctx:       runtime.Context,
	root:      View,   // embedded by the app: the margin box natively, the border box under the core's layout
	box:       rawptr, // backend: GradientDrawable global ref / the CSS class + 1 (Linux) / HBRUSH; nil on Apple and the web
}

// What _container_update re-applies from h.container: the background color, the width / height,
// the pressed tint (container_fill).
@(private) Container_Part :: enum u8 {Color, Size, Pressed}
@(private) Container_Parts :: bit_set[Container_Part; u8]

// Never negative, as Flutter asserts (a debug build warns).
@(private)
insets_clamped :: proc(i: Insets, name: string, loc := #caller_location) -> Insets {
	if ODIN_DEBUG && (i.left < 0 || i.top < 0 || i.right < 0 || i.bottom < 0) do log.warnf("nv: a negative %s counts as 0 (%v)", name, i, location = loc)
	return {max(i.left, 0), max(i.top, 0), max(i.right, 0), max(i.bottom, 0)}
}

container_create :: proc(c: Container, loc := #caller_location) -> Container_Handle {
	h := handle_new(Container_State, loc)
	h.container = c
	h.container.margin = insets_clamped(c.margin, "Container.margin", loc)
	h.container.padding = insets_clamped(c.padding, "Container.padding", loc)
	h.scope = scope_current()
	h.ctx = context
	g_backend.container_init(h)
	node_new(h.root, Node_Box{&h.container, node_of(c.child)})
	if c.on_tap != nil do auto_register(.Container, h, h.root)
	return handle_of(h)
}

// The background to paint: `color`, with the ink over it while pressed.
@(private)
container_fill :: proc(h: ^Container_State) -> Color {
	c := h.container.color
	if !h.pressed do return c
	ink := h.container.ink
	if ink.a <= 0 {
		ink = theme_palette().text
		ink.a = 0.12
	}
	a := ink.a + c.a * (1 - ink.a)
	if a <= 0 do return {}
	mix :: proc(i, b, ia, ba, a: f32) -> f32 { return (i * ia + b * ba * (1 - ia)) / a }
	return {mix(ink.r, c.r, ink.a, c.a, a), mix(ink.g, c.g, ink.a, c.a, a), mix(ink.b, c.b, ink.a, c.a, a), a}
}

// Called by the backends when a press starts or ends (a release, a cancel, the pointer leaving).
@(private)
container_press_notify :: proc(h: ^Container_State, down: bool) {
	if h.pressed == down || (down && h.container.on_tap == nil) do return
	callback_enter()
	defer callback_exit()
	h.pressed = down
	g_backend.container_update(h, {.Pressed})
}

// Called by the backends for a tap: a press released inside.
@(private)
container_tap_notify :: proc(h: ^Container_State) {
	if h.container.on_tap == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_tap")
	h.container.on_tap(h.container.user)
}

@(private)
container_view :: proc(handle: Container_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Replaces the background color (alpha 0 removes it).
container_set_color :: proc(handle: Container_Handle, color: Color, loc := #caller_location) {
	h, ok := handle_get(handle, "container_set_color", loc)
	if !ok do return
	h.container.color = color
	g_backend.container_update(h, {.Color})
}

// Replaces `width` / `height` (0 = from the child), as Container's.
container_set_size :: proc(handle: Container_Handle, width, height: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "container_set_size", loc)
	if !ok do return
	if h.container.width == width && h.container.height == height do return
	h.container.width, h.container.height = width, height
	g_layout_dirty = true
	g_backend.container_update(h, {.Size})
}

// Flutter's LayoutBuilder: `child` fills the view, which fills the slot its parent gives it (give
// it flex > 0 or a stretched cross axis: its own size must not depend on what on_layout changes).
// `on_layout` runs when the view first gets a size and whenever that size changes, before the new
// size is painted where the platform allows, so it can `view_set_hidden` / `container_set_size`
// inside. Never for 0 × 0 (hidden, not laid out yet): shown again at its last size, it is not told.
Layout :: struct {
	child:     View,
	on_layout: proc(user: rawptr, width, height: f64), // points / dp
	user:      rawptr,
}

Layout_Handle :: Handle(Layout_State)

@(private) Layout_State :: struct {
	slot: Slot_Id,
	layout:    Layout,
	scope:     ^Scope,
	ctx:       runtime.Context,
	root:      View,   // embedded by the app
	native:    rawptr, // backend data
	size:      [2]f64, // the last size reported; {} before the first
	notifying: bool,
	again:     bool,   // a new size arrived during on_layout (Windows re-enters synchronously)
}

layout_create :: proc(l: Layout, loc := #caller_location) -> Layout_Handle {
	assert(l.child != nil, "nv.layout_create: the child is a view", loc = loc)
	h := handle_new(Layout_State, loc)
	h.layout = l
	h.ctx = context
	g_backend.layout_init(h)
	node_new(h.root, Node_Builder{node_of(l.child), proc(user: rawptr, width, height: f64) { layout_notify((^Layout_State)(user), width, height) }, h})
	return handle_of(h)
}

@(private)
layout_view :: proc(handle: Layout_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// The size last reported to on_layout (0, 0 before the first).
layout_size :: proc(handle: Layout_Handle, loc := #caller_location) -> (width, height: f64) {
	h, ok := handle_get(handle, "layout_size", loc)
	if !ok do return 0, 0
	return h.size.x, h.size.y
}

// An answer that keeps resizing the Layout itself stops after this many passes.
@(private) LAYOUT_MAX_PASSES :: 4

// Called by the backends with the view's size, whenever it may have changed.
@(private)
layout_notify :: proc(h: ^Layout_State, width, height: f64) {
	if width <= 0 || height <= 0 do return
	s := [2]f64{width, height}
	if s == h.size || h.layout.on_layout == nil || !scope_live(h.scope) do return
	h.size = s
	if h.notifying {
		h.again = true
		return
	}
	h.notifying = true
	defer h.notifying = false
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_layout")
	for _ in 0 ..< LAYOUT_MAX_PASSES {
		h.again = false
		h.layout.on_layout(h.layout.user, h.size.x, h.size.y)
		if !h.again || !scope_live(h.scope) do break
	}
}

// Flutter's SingleChildScrollView, vertical: `child` laid out at its height for the view's width
// and scrolled natively when it is taller; a shorter one sits at the top. Where the platform shows
// a classic scroll bar (Windows, the web on desktops, macOS with legacy scrollers), an overflowing
// child is laid out that much narrower. The natural height is the child's, at most `max_height`
// when > 0 (a dialog body); in a Column give it flex > 0 to take what is left. Everything inside
// is built and laid out once (a ListView builds rows: use List or Canvas_List for long lists).
// Scrolling costs the core nothing: no layout and no callback.
Scroll :: struct {
	child:      View,
	// Instead of `child`: builds it, in a scope of its own, and again at each scroll_rebuild.
	build:      proc(user: rawptr, scroll: Scroll_Handle) -> View,
	max_height: f64, // 0: none
	// Optional: Flutter's RefreshIndicator (Material 2) on every platform. A touch drag that starts
	// with the content at its top (macOS: a touchpad's scroll) pulls the indicator down; let go a
	// quarter of the view's height down, it calls on_refresh and shrinks away. Not the mouse.
	on_refresh:         proc(user: rawptr),
	user:               rawptr, // build's and on_refresh's
	refresh_color:      Color, // the indicator's arc; alpha 0 = the palette's accent
	refresh_background: Color, // its circle; alpha 0 = #FAFAFA
	// Optional, as Canvas_List's, in content points. A press (touch or mouse) that goes sideways past
	// the slop, more than down and before the Scroll scrolled, asks `hdrag` (start true, where it went
	// down); true takes it: the press under it is cancelled, the Scroll doesn't scroll, each move
	// reports its dx and hdrag_end the release. `hwheel`: a touchpad's or a wheel's sideways scroll
	// (true: taken). `barrier`: a press went down there; true swallows it (nothing under it is
	// pressed), the Scroll still scrolls.
	hdrag:     proc(user: rawptr, x, y, dx: f64, start: bool) -> bool,
	hdrag_end: proc(user: rawptr, cancelled: bool),
	hwheel:    proc(user: rawptr, x, y, dx: f64) -> bool,
	barrier:   proc(user: rawptr, x, y: f64) -> bool,
}

// How far a press moves sideways before Scroll.hdrag hears of it (points / dp).
@(private) SCROLL_HDRAG_SLOP :: 10.0

// What a backend does with a press event it gave scroll_press (NvScrollView's and nv.js's ints).
@(private) Press_Verdict :: enum i32 {
	Pass,    // the platform's, and so is the rest of the press: no need to give more of it
	Watch,   // the platform's for now: give its moves and its end
	Swallow, // the barrier's, from the Down on: nothing under the Scroll hears of it (the Scroll still scrolls)
	Take,    // hdrag's from this move on: cancel the press under the Scroll and the Scroll's own drag
	Held,    // hdrag's: the platform doesn't see this event; give the rest
}

// The press scroll_press follows: the primary pointer's (a touch, a pen or the left button).
@(private) Scroll_Press :: struct {
	at:        [2]f64, // where it went down, viewport points
	last_x:    f64,    // the last move's x
	offset:    f64,    // the Scroll's offset then: moved, the press is the Scroll's
	watching:  bool,   // hdrag may still take it
	taken:     bool,   // hdrag has it
	swallowed: bool,   // the barrier has it
}

// The hooks a backend watches for: 1 hdrag, 2 hwheel, 4 barrier (NvScrollView's and nv.js's flags).
@(private)
scroll_hook_flags :: proc(h: ^Scroll_State) -> int {
	flags := 0
	if h.scroll.hdrag != nil do flags |= 1
	if h.scroll.hwheel != nil do flags |= 2
	if h.scroll.barrier != nil do flags |= 4
	return flags
}

Scroll_Handle :: Handle(Scroll_State)

@(private) Scroll_State :: struct {
	slot: Slot_Id,
	scroll:   Scroll,
	root:     View,   // embedded by the app
	native:   rawptr, // backend: the content holder (the child's parent), else nil
	content:  [2]f64, // the child's laid out size
	viewport: [2]f64, // the view's
	keyboard: f64,    // g_keyboard_inset when the viewport's height last changed
	offset:   f64,    // scroll_to's, clamped (the Offset part)
	pending:  bool,   // scroll_to before the first layout
	wanted:   Maybe(f64), // backend: an offset the platform can't take yet (GTK before its allocation)
	waits:    int,        // backend: frames `wanted` has waited
	// With build: the child's scope (part of `scope`) and node.
	child_scope: ^Scope,
	child_node:  ^Node,
	building:    bool,
	// With on_refresh: the overlay over root (the view embedded by the app) and the indicator on it.
	scope:    ^Scope,
	outer:    View,
	pull:     Refresh_Indicator,
	pull_overlay: ^Overlay_Handle,
	pull_canvas:  Canvas_Handle,
	pull_timer:   ^Timer,  // the settling animation's next frame
	pull_frame:   [3]f64,  // pos, scale and the canvas's unclipped top, as drawn
	pull_placed:  [2]f64,  // the canvas's top and height as placed; height 0: hidden
	drag_top:     bool,    // backend: the drag under way began at the top, so it may pull
	drag_pull:    bool,    // backend: and went down past PULL_SLOP: the pull's
	drag_y:       f64,     // backend: where it began, or how far it went
	list:         ^View_List_State, // the View_List this scrolls, else nil
	press:        Scroll_Press,
}

// What _scroll_update re-applies: the content size (h.content in h.viewport), the offset (h.offset).
@(private) Scroll_Part :: enum u8 {Content, Offset}
@(private) Scroll_Parts :: bit_set[Scroll_Part; u8]

scroll_create :: proc(s: Scroll, loc := #caller_location) -> Scroll_Handle {
	assert((s.child != nil) != (s.build != nil), "nv.scroll_create: a child view or a build", loc = loc)
	h := handle_new(Scroll_State, loc)
	h.scroll = s
	h.scope = scope_current()
	if s.build != nil {
		scroll_build(h)
		scope_on_dispose(proc(data: rawptr) {
			h := (^Scroll_State)(data)
			if h.child_scope != nil do scope_destroy(h.child_scope) // its views went with the Scroll's
			h.child_scope = nil
		}, h)
	} else {
		h.child_node = node_of(s.child)
	}
	g_backend.scroll_init(h)
	node_new(h.root, Node_Scroll{h, h.child_node})
	if s.on_refresh != nil {
		h.pull_overlay = overlay_new(h.root)
		h.outer = h.pull_overlay.root
	}
	auto_register(.Scroll, h, h.outer != nil ? h.outer : h.root) // view(h), so find_widget matches it
	if s.on_refresh != nil {
		h.pull_canvas = canvas_create({user = h, on_draw = scroll_pull_draw, see_through = true})
		c := view(h.pull_canvas)
		overlay_put(h.pull_overlay, c, {h = .Center, width = PULL_BOX, height = PULL_BOX}, true)
		view_hide(c, true)
		scope_on_dispose(proc(data: rawptr) {
			h := (^Scroll_State)(data)
			if h.pull_timer != nil do h.pull_timer.cancelled = true
		}, h)
	}
	return handle_of(h)
}

// Builds the child in a new scope of its own (part of the Scroll's, so a pop detaches it too).
@(private)
scroll_build :: proc(h: ^Scroll_State) {
	h.child_scope, _ = scope_child_begin(h.scope)
	callback_in(h.slot, "build")
	h.building = true
	child := h.scroll.build(h.scroll.user, handle_of(h))
	h.building = false
	assert(child != nil, "nv.Scroll.build returned no view")
	h.scroll.child = child
	h.child_node = node_of(child) // in sc: a view nv didn't make gets its node there
}

// Builds a Scroll's child again with its `build` and shows it in place of the old one, whose
// widgets call the app no more and are freed (their handles die) once their views are gone. The
// offset stays where it still fits.
scroll_rebuild :: proc(handle: Scroll_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "scroll_rebuild", loc)
	if !ok || !scope_live(h.scope) do return
	assert(h.scroll.build != nil, "nv.scroll_rebuild: the Scroll has no build", loc = loc)
	assert(!h.building, "nv.scroll_rebuild inside the Scroll's own build", loc = loc)
	old, old_scope := h.scroll.child, h.child_scope
	scope_child_detach(old_scope)
	scroll_build(h)
	if k, is := &g_nodes[h.root].kind.(Node_Scroll); is do k.child = h.child_node
	g_layout_dirty = true
	g_backend.scroll_set_child(h, old, old_scope) // retires old_scope now or later
}

@(private)
scroll_view :: proc(handle: Scroll_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.outer != nil ? h.outer : h.root
}

// Called by the backends (only with on_refresh): a touch drag that began with the content at its
// top is `pull` points down from where it began (Move, never negative), let go (Up) or taken
// from it (Cancel). Brackets itself.
@(private)
scroll_pull_notify :: proc(h: ^Scroll_State, kind: Pointer, pull: f64) {
	if h.scroll.on_refresh == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	#partial switch kind {
	case .Move:
		if refresh_indicator_drag(&h.pull, -max(pull, 0), h.viewport.y, true) do scroll_pull_frame(h)
	case .Up, .Cancel:
		if kind == .Cancel do h.pull.armed = false // a cancelled pull slides back
		pulled, refresh := refresh_indicator_release(&h.pull)
		if !pulled do return
		scroll_pull_frame(h)
		if refresh {
			callback_in(h.slot, "on_refresh")
			h.scroll.on_refresh(h.scroll.user)
		}
	}
}

// Called by the backends whenever the platform's offset moved (the user, a fling, scroll_to): a
// View_List's cue.
@(private)
scroll_scrolled :: proc(h: ^Scroll_State) {
	if h.list == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	view_list_scrolled(h.list)
}

// Called by the backends with Scroll.barrier or .hdrag set, for the primary press over the
// Scroll's content (viewport points); the verdict says what the platform does with the event. Down
// asks the barrier (Swallow), else hdrag watches the press (Watch); `barrier` false: the backend
// asked it already (scroll_press_barrier). A watched press whose move goes sideways past `slop`,
// more than down, before the Scroll scrolled (its offset moved, its pull began, or `scrolled`: the
// platform's own drag began or a child claimed the press) asks hdrag, which may Take it: each move
// then reports its dx, and the Up or Cancel hdrag_end. A Down ends a taken press whose end never
// came. Once the Scroll's page is gone the app hears nothing more, but the verdicts go on.
@(private)
scroll_press :: proc(h: ^Scroll_State, kind: Pointer, x, y: f64, scrolled := false, slop := SCROLL_HDRAG_SLOP, barrier := true) -> Press_Verdict {
	p := &h.press
	live := scope_live(h.scope)
	callback_enter()
	defer callback_exit()
	switch kind {
	case .Down:
		if p.taken do scroll_hdrag_end(h, true)
		p^ = {}
		if barrier && scroll_press_barrier(h, x, y) do return .Swallow
		if h.scroll.hdrag == nil || !live do return .Pass
		p^ = {at = {x, y}, last_x = x, offset = g_backend.scroll_offset(h), watching = true}
		return .Watch
	case .Move:
		if p.swallowed do return .Swallow
		if !p.watching && !p.taken do return .Pass
		dx := x - p.last_x
		p.last_x = x
		if !live {
			p.watching = false
			return p.taken ? .Held : .Pass
		}
		off := g_backend.scroll_offset(h)
		if p.taken {
			callback_in(h.slot, "hdrag")
			h.scroll.hdrag(h.scroll.user, x, y + off, dx, false)
			return .Held
		}
		ax, ay := abs(x - p.at.x), abs(y - p.at.y)
		if scrolled || h.drag_pull || off != p.offset || (ay > slop && ay >= ax) {
			p.watching = false // the Scroll's
			return .Pass
		}
		if ax <= slop || ax <= ay do return .Watch
		p.watching = false
		callback_in(h.slot, "hdrag")
		if !h.scroll.hdrag(h.scroll.user, p.at.x, p.at.y + off, 0, true) do return .Pass
		p.taken = true
		if scope_live(h.scope) do h.scroll.hdrag(h.scroll.user, x, y + off, dx, false) // the start may have popped the page
		return .Take
	case .Up, .Cancel:
		taken, swallowed := p.taken, p.swallowed
		if taken do scroll_hdrag_end(h, kind == .Cancel)
		p^ = {}
		return taken ? .Held : swallowed ? .Swallow : .Pass
	}
	return .Pass
}

// The barrier's answer for a press going down at x, y (viewport points); true swallows the press.
@(private)
scroll_press_barrier :: proc(h: ^Scroll_State, x, y: f64) -> bool {
	if h.scroll.barrier == nil || !scope_live(h.scope) do return false
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "barrier")
	if !h.scroll.barrier(h.scroll.user, x, y + g_backend.scroll_offset(h)) do return false
	h.press.watching, h.press.swallowed = false, true
	return true
}

// hdrag lets go of the press it took.
@(private = "file")
scroll_hdrag_end :: proc(h: ^Scroll_State, cancelled: bool) {
	h.press.taken = false
	if h.scroll.hdrag_end == nil || !scope_live(h.scope) do return
	callback_in(h.slot, "hdrag_end")
	h.scroll.hdrag_end(h.scroll.user, cancelled)
}

// Called by the backends with Scroll.hwheel set: a sideways scroll of dx at x, y (viewport points).
@(private)
scroll_hwheel_notify :: proc(h: ^Scroll_State, x, y, dx: f64) -> bool {
	if h.scroll.hwheel == nil || !scope_live(h.scope) do return false
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "hwheel")
	return h.scroll.hwheel(h.scroll.user, x, y + g_backend.scroll_offset(h), dx)
}

// The indicator as its state is now: the canvas placed at the circle (clipped at the Scroll's
// top, hidden when nothing shows) and redrawn, and while it settles a timer for the next frame.
@(private)
scroll_pull_frame :: proc(h: ^Scroll_State) {
	pos, scale, shown := refresh_indicator_step(&h.pull)
	top := refresh_indicator_top(pos) - (PULL_BOX - PULL_SIZE) / 2
	h.pull_frame = {pos, scale, top}
	placed := [2]f64{max(top, 0), shown ? PULL_BOX + min(top, 0) : 0}
	if placed.y <= 0 do placed = {}
	c := view(h.pull_canvas)
	if placed != h.pull_placed {
		if placed.y > 0 do overlay_put(h.pull_overlay, c, {h = .Center, margin = {top = placed.x}, width = PULL_BOX, height = placed.y}, false)
		if (placed.y > 0) != (h.pull_placed.y > 0) do view_hide(c, placed.y <= 0)
		h.pull_placed = placed
	}
	if placed.y > 0 do canvas_redraw(h.pull_canvas)
	if !shown || h.pull.state == .Drag || h.pull_timer != nil do return
	h.pull_timer = timer_start(PULL_FRAME_MS, proc(user: rawptr) {
		h := (^Scroll_State)(user)
		h.pull_timer = nil // timer_fire frees it
		if scope_live(h.scope) do scroll_pull_frame(h)
	}, h)
}

@(private)
scroll_pull_draw :: proc(user: rawptr, p: ^Painter, width, height: f64) {
	h := (^Scroll_State)(user)
	f := h.pull_frame
	arc := h.scroll.refresh_color.a > 0 ? h.scroll.refresh_color : theme_palette().accent
	circle := h.scroll.refresh_background.a > 0 ? h.scroll.refresh_background : PULL_BACKGROUND
	refresh_progress_draw(p, width / 2, PULL_BOX / 2 + min(f[2], 0), f[0] * 0.75, min(1, f[0] * PULL_LIMIT), f[1], arc, circle)
}

// How far the content is scrolled, in points from its top (the platform's position now).
scroll_offset :: proc(handle: Scroll_Handle, loc := #caller_location) -> f64 {
	h, ok := handle_get(handle, "scroll_offset", loc)
	if !ok do return 0
	return g_backend.scroll_offset(h)
}

// Scrolls to `y` points from the content's top, without animation, clamped to the content.
scroll_to :: proc(handle: Scroll_Handle, y: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "scroll_to", loc)
	if !ok do return
	h.offset = y
	h.pending = h.viewport.y <= 0 || g_layout_dirty // the content may change before the next layout
	if !h.pending do scroll_apply_offset(h)
}

@(private)
scroll_apply_offset :: proc(h: ^Scroll_State) {
	h.pending = false
	h.offset = clamp(h.offset, 0, max(h.content.y - h.viewport.y, 0))
	g_backend.scroll_update(h, {.Offset})
}

// The child's distance from the container's outer edge, per side.
@(private)
container_frame :: proc "contextless" (h: ^Container_State) -> Insets {
	c := &h.container
	b := c.border_width
	return {c.margin.left + b + c.padding.left, c.margin.top + b + c.padding.top,
		c.margin.right + b + c.padding.right, c.margin.bottom + b + c.padding.bottom}
}

// Text; `heading` makes it a heading (bold and a little larger), `style` overrides the theme's
// heading / body style (a loaded `Text_Style.font` replaces the system font; then `heading` only
// picks the heading size: load a bold face for bold text). One line per "\n" unless `wrap`, which
// also breaks lines at the label's width (its height follows: a Column, a dialog or a Stack layer
// gives it its width first). `align` places the lines in a frame wider than the text.
Label :: struct {
	text:    string, // copied
	heading: bool,
	style:   Text_Style,
	align:   Text_Align,
	wrap:    bool,
	// With wrap: at most this many lines, the last cut with an ellipsis; 0 = no limit.
	max_lines: int,
	// Runs before `text`, each in its style over the label's (zero fields inherit); copied, fixed
	// at creation (label_set_text replaces only `text`).
	spans:   []Text_Span,
	// The web: the text links to this URL (an <a>, a new tab), so the browser can open or copy it;
	// a plain click inside a tap row is the row's. Elsewhere none. Copied, fixed at creation.
	link:    string,
}

Text_Span :: struct {
	text:  string,
	style: Text_Style,
}

// Where text sits across its frame; Start and End follow the reading direction.
Text_Align :: enum u8 { Start, Center, End }

Label_Handle :: Handle(Label_State)

@(private) Label_State :: struct {
	slot: Slot_Id,
	label: Label, // label.text is an owned copy, kept current by label_set_text
	root:  View,  // the NSTextField* / UILabel* / TextView / GtkLabel* / Static HWND, embedded by the app
}

// What _label_update re-applies from h.label.
@(private) Label_Part :: enum u8 {Text}
@(private) Label_Parts :: bit_set[Label_Part; u8]

label_create :: proc(l: Label, loc := #caller_location) -> Label_Handle {
	h := handle_new(Label_State, loc)
	h.label = l
	h.label.text = strings.clone(l.text, nv_heap())
	h.label.link = strings.clone(l.link, nv_heap())
	h.label.style = text_style_merge(l.style, l.heading ? g_theme.heading : g_theme.body)
	font_retain(h.label.style.font)
	h.label.spans = nil // never the app's slice: label_dispose frees it
	if len(l.spans) > 0 {
		h.label.spans = make([]Text_Span, len(l.spans), nv_heap())
		for sp, i in l.spans {
			h.label.spans[i] = {strings.clone(sp.text, nv_heap()), text_style_merge(sp.style, h.label.style)}
			font_retain(h.label.spans[i].style.font)
		}
	}
	scope_on_dispose(label_dispose, h)
	g_backend.label_init(h)
	n := node_new_measured(h.root)
	if l.wrap {
		leaf := &n.kind.(Node_Leaf)
		leaf.wrap, leaf.user = label_wrap_height, h
	}
	auto_register(.Label, h, h.root)
	return handle_of(h)
}

// A wrapping label's height at `width` (the backend breaks the lines).
@(private)
label_wrap_height :: proc(n: ^Node, width: f64) -> f64 {
	return g_backend.label_measure_wrapped((^Label_State)(n.kind.(Node_Leaf).user), width)
}

// The spans' text, then `text`.
@(private)
label_full_text :: proc(h: ^Label_State, allocator := context.allocator) -> string {
	if len(h.label.spans) == 0 do return strings.clone(h.label.text, allocator)
	b := strings.builder_make(allocator)
	for sp in h.label.spans do strings.write_string(&b, sp.text)
	strings.write_string(&b, h.label.text)
	return strings.to_string(b)
}

@(private)
label_dispose :: proc(data: rawptr) {
	h := (^Label_State)(data)
	delete(h.label.text, nv_heap())
	delete(h.label.link, nv_heap())
	font_free(h.label.style.font)
	for sp in h.label.spans {
		delete(sp.text, nv_heap())
		font_free(sp.style.font)
	}
	delete(h.label.spans, nv_heap())
}

@(private)
label_view :: proc(handle: Label_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Replaces the text; `text` is copied. The size of a flex-0 label follows on the next layout.
label_set_text :: proc(handle: Label_Handle, text: string, loc := #caller_location) {
	h, ok := handle_get(handle, "label_set_text", loc)
	if !ok do return
	old := h.label.text
	h.label.text = strings.clone(text, nv_heap())
	delete(old, nv_heap())
	node_remeasure(h.root)
	g_backend.label_update(h, {.Text})
}

// Single-line text input. Callbacks get the current text, valid only during the call. `style` is
// as on Label.
Input :: struct {
	text:        string, // initial text
	placeholder: string,
	on_change:   proc(user: rawptr, text: string), // optional; on every edit by the user
	on_submit:   proc(user: rawptr, text: string), // optional; Return / Enter / the keyboard's Done key
	user:        rawptr,
	style:       Text_Style, // over the theme's body style
	keyboard:    Keyboard,
	secure:      bool,       // a password field: the text is masked
	plain:       bool,       // no frame, border, background or focus ring: the app draws the field around it
	lines:       int,        // > 1: a multi-line field this many lines high; Return inserts a newline (no on_submit)
}

// The soft keyboard an Input asks for (iOS, Android, the web's inputmode); the desktops ignore it.
// Sentences capitalizes the first letter of each sentence.
Keyboard :: enum { Text, Sentences, Number, Signed_Number, Decimal }

Input_Handle :: Handle(Input_State)

@(private) Input_State :: struct {
	slot: Slot_Id,
	input:    Input,
	scope:    ^Scope,
	ctx:      runtime.Context,
	root:     View,   // view embedded by the app
	field:    rawptr, // NSTextField* / UITextField* / EditText / GtkEntry* / Edit HWND
	delegate: rawptr, // delegate / target / listener object, where the platform needs one
	silent:   bool,   // set during input_set_text, which never reports a change
	fill:     Color,  // input_set_fill's
	brush:    rawptr, // Windows: the fill's HBRUSH
}

input_create :: proc(i: Input, loc := #caller_location) -> Input_Handle {
	h := handle_new(Input_State, loc)
	h.input = i
	h.input.style = text_style_unspaced(text_style_merge(i.style, g_theme.body))
	h.ctx = context
	font_retain(h.input.style.font)
	scope_on_dispose(input_dispose, h)
	g_backend.input_init(h)
	leaf := &node_new_measured(h.root).kind.(Node_Leaf)
	leaf.input = h // a Scroll keeps it in view as the soft keyboard comes up
	auto_register(.Input, h, h.root, View(h.field))
	return handle_of(h)
}

@(private)
input_dispose :: proc(data: rawptr) {
	font_free((^Input_State)(data).input.style.font)
}

@(private)
input_view :: proc(handle: Input_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Returns a copy of the current text.
input_text :: proc(handle: Input_Handle, allocator := context.allocator, loc := #caller_location) -> string {
	h, ok := handle_get(handle, "input_text", loc)
	if !ok do return ""
	return g_backend.input_text(h, allocator)
}

// Replaces the text without calling `on_change`.
input_set_text :: proc(handle: Input_Handle, text: string, loc := #caller_location) {
	h, ok := handle_get(handle, "input_set_text", loc)
	if !ok do return
	h.silent = true
	g_backend.input_set_text(h, text)
	h.silent = false
}

// What a plain input lies on. Windows paints it behind the text, as an edit can't show the canvas
// under it; the other backends' plain fields are transparent and ignore it. Alpha 0: the parent's.
input_set_fill :: proc(handle: Input_Handle, color: Color, loc := #caller_location) {
	h, ok := handle_get(handle, "input_set_fill", loc)
	if !ok do return
	if !scope_live(h.scope) || h.fill == color do return
	h.fill = color
	when ODIN_OS == .Windows do input_fill_changed(h)
}

// Gives the field the keyboard focus (and shows the soft keyboard on iOS / Android), selecting all
// of its text with `select_all`. Call it once the field is shown: after `build` returned, or after
// `dialog_show` for a field in the dialog.
input_focus :: proc(handle: Input_Handle, select_all := false, loc := #caller_location) {
	h, ok := handle_get(handle, "input_focus", loc)
	if !ok do return
	if !scope_live(h.scope) do return
	g_backend.input_focus(h, select_all)
}

// Takes the keyboard focus, and with it the soft keyboard, from the field; nothing when it doesn't have it.
input_unfocus :: proc(handle: Input_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "input_unfocus", loc)
	if !ok do return
	if !scope_live(h.scope) do return
	g_backend.input_unfocus(h)
}

// Whether the field is the window's focus, kept while the window is inactive. False once its
// scope is detached (a rebuilt Scroll's old child).
input_focused :: proc(handle: Input_Handle, loc := #caller_location) -> bool {
	h, ok := handle_get(handle, "input_focused", loc)
	return ok && input_has_focus(h)
}

@(private)
input_has_focus :: proc(h: ^Input_State) -> bool {
	return scope_live(h.scope) && g_backend.input_focused(h)
}

// Called by the backends when the text changed or was submitted; `cb` is on_change or on_submit.
@(private)
input_notify :: proc(h: ^Input_State, cb: proc(user: rawptr, text: string)) {
	if h.silent || cb == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, cb == h.input.on_change ? "on_change" : "on_submit")
	cb(h.input.user, g_backend.input_text(h, context.temp_allocator))
}

// Push button with a text title, an optional icon before it. `style` is as on Label; `kind` picks
// the platform's look (Material's elevated / filled / text / outlined buttons).
Button :: struct {
	title:    string, // copied
	on_click: proc(user: rawptr), // optional
	user:     rawptr,
	style:    Text_Style, // over the theme's body style; a Filled button's text color defaults to white
	kind:     Button_Kind,
	color:    Color, // Filled: the fill, else the text (and an Outlined frame); alpha 0 = the theme's accent where the kind uses one
	icon:     Icon,  // before the title; .None for none
}

// Default: the platform's own push button. Filled: the accent's fill, white text. Text: no frame,
// the accent's text. Outlined: a thin frame around the accent's text. Icon: Material's IconButton,
// no frame, padding or minimum size, its content centred (`icon`, or the title in the style's font,
// e.g. an icon font's glyph) in `color`, else the style's colour, else the platform's text colour;
// a round ink when pressed. Size it with a Container (48 × 48 in Material).
Button_Kind :: enum u8 { Default, Filled, Text, Outlined, Icon }

Button_Handle :: Handle(Button_State)

@(private) Button_State :: struct {
	slot: Slot_Id,
	button:  Button, // button.title is an owned copy, kept current by button_set_title
	scope:   ^Scope,
	ctx:     runtime.Context,
	root:    View,   // view embedded by the app
	control: rawptr, // NSButton* / UIButton* / Button / GtkButton* / Button HWND
	target:  rawptr, // target / listener object, where the platform needs one
	disabled: bool,  // button_set_enabled(false): greyed, no on_click
}

// What _button_update re-applies from h.button (and h.disabled).
@(private) Button_Part :: enum u8 {Title, Enabled, Color}
@(private) Button_Parts :: bit_set[Button_Part; u8]

button_create :: proc(b: Button, loc := #caller_location) -> Button_Handle {
	h := handle_new(Button_State, loc)
	h.button = b
	h.button.title = strings.clone(b.title, nv_heap())
	h.button.style = text_style_unspaced(text_style_merge(b.style, g_theme.body))
	h.ctx = context
	font_retain(h.button.style.font)
	scope_on_dispose(button_dispose, h)
	g_backend.button_init(h)
	node_new_measured(h.root)
	auto_register(.Button, h, h.root, View(h.control))
	return handle_of(h)
}

@(private)
button_dispose :: proc(data: rawptr) {
	h := (^Button_State)(data)
	delete(h.button.title, nv_heap())
	font_free(h.button.style.font)
}

@(private)
button_view :: proc(handle: Button_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Replaces the title; `title` is copied. The size of a flex-0 button follows on the next layout.
button_set_title :: proc(handle: Button_Handle, title: string, loc := #caller_location) {
	h, ok := handle_get(handle, "button_set_title", loc)
	if !ok do return
	old := h.button.title
	h.button.title = strings.clone(title, nv_heap())
	delete(old, nv_heap())
	node_remeasure(h.root)
	g_backend.button_update(h, {.Title})
}

// Greys the button out (false) or back; a disabled button calls no on_click.
button_set_enabled :: proc(handle: Button_Handle, enabled: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "button_set_enabled", loc)
	if !ok || h.disabled == !enabled do return
	h.disabled = !enabled
	g_backend.button_update(h, {.Enabled})
}

// Replaces `Button.color` (a lock icon following its state); the size stays.
button_set_color :: proc(handle: Button_Handle, color: Color, loc := #caller_location) {
	h, ok := handle_get(handle, "button_set_color", loc)
	if !ok || h.button.color == color do return
	h.button.color = color
	g_backend.button_update(h, {.Color})
}

// Called by the backends when the button was clicked.
@(private)
button_notify :: proc(h: ^Button_State) {
	if h.disabled || h.button.on_click == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.slot, "on_click")
	h.button.on_click(h.button.user)
}

// Flutter's class for a button kind, as automation reports it.
@(private)
button_auto_type :: proc "contextless" (k: Button_Kind) -> string {
	switch k {
	case .Default:  return "ElevatedButton"
	case .Filled:   return "FilledButton"
	case .Text:     return "TextButton"
	case .Outlined: return "OutlinedButton"
	case .Icon:     return "IconButton"
	}
	return ""
}

// Flutter's class for a toggle kind, as automation reports it.
@(private)
TOGGLE_AUTO_TYPE := [Toggle_Kind]string{.Switch = "Switch", .Checkbox = "Checkbox", .Radio = "Radio"}

// RGBA, each 0..1.
Color :: [4]f32

// Packed 0xAARRGGBB (android.graphics.Color, GDI+).
@(private)
color_argb :: proc "contextless" (c: Color) -> u32 {
	b :: proc "contextless" (f: f32) -> u32 { return u32(clamp(f, 0, 1) * 255 + 0.5) }
	return b(c.a) << 24 | b(c.r) << 16 | b(c.g) << 8 | b(c.b)
}

// A press: Down, Moves while held, then Up, or Cancel when it ends without a tap (the platform took
// the touch, or a tooltip's long press showed its bubble); after a Cancel the press sends nothing.
Pointer :: enum { Down, Move, Up, Cancel }

// The keys a canvas's on_key reports.
Key :: enum { Left, Right, Up, Down, Escape, Enter, Tab, Space, Page_Up, Page_Down, Home, End }

// The modifier keys.
Modifier :: enum { Shift, Ctrl, Alt, Cmd }
Modifiers :: bit_set[Modifier; u8]

@(private) g_modifiers: Modifiers

// The core's clock for its animations and press timing; the widget tester sets g_clock to its fake one.
@(private) g_clock: proc() -> time.Tick

// The clock for animations: the real one, or the widget tester's fake one (an app's canvas
// animation follows tester_pump with it).
clock_tick :: proc() -> time.Tick {
	return g_clock != nil ? g_clock() : time.tick_now()
}

// The modifier keys held during the canvas callback that runs (on_pointer, on_scroll, on_scale);
// empty outside one and where the platform has no keyboard to read them from (iOS).
modifiers :: proc "contextless" () -> Modifiers {
	return g_modifiers
}

// Custom-drawn view. `on_draw` runs whenever the platform repaints; call `canvas_redraw` after
// the state it draws changed. Units are points / dp with the origin top-left. The canvas has no
// natural size, so give it `flex` > 0 in a Row / Column. `on_scroll` reports the mouse wheel and
// touchpad scrolling over the canvas (a touch screen drags, which `on_pointer` reports): the
// distance in points the content should move, positive `dy` to see what is below (the content
// moves up), positive `dx` to see what is right. A wheel notch is SCROLL_LINE.
Canvas :: struct {
	on_draw:    proc(user: rawptr, p: ^Painter, width, height: f64),
	on_pointer: proc(user: rawptr, kind: Pointer, x, y: f64), // optional; Move only while pressed, Up or Cancel ends
	on_scroll:  proc(user: rawptr, dx, dy: f64),             // optional
	user:       rawptr,
	// Drawn on the GPU where the backend can (Linux: OpenGL through nanovg); elsewhere a plain
	// canvas. Without on_pointer, on_scroll, on_scale or on_key it is not a pointer target: what is
	// under it gets the press (canvas_passive).
	gpu:        bool,
	// Optional: a pinch, two fingers on a touch screen or a touchpad's magnify / rotate. Down as it
	// starts, Move as it changes, Up when it ends; `scale` and `vscale` (the fingers' vertical
	// span, 1 when the platform has none) since Down, (fx, fy) the focal point, `rotation` the
	// fingers' turn since Down in degrees, clockwise on screen (0 where the platform has none). A
	// press it interrupts gets no Up (the app ends it at the pinch's Down), and on_pointer waits
	// until the pinch ends; a finger still down then may go on with Moves and an Up (Android).
	on_scale:   proc(user: rawptr, kind: Pointer, scale, vscale, fx, fy, rotation: f64),
	// Optional: a key while the canvas has the keyboard focus (canvas_focus, or a press on it).
	// A held key repeats as downs; every down gets its up, a lost focus sends the ups. True: handled,
	// so the platform doesn't act on it too (focus moves, scrolling, the browser's keys).
	on_key:     proc(user: rawptr, key: Key, down: bool) -> bool,
	// Where it paints nothing or translucently, what is under it shows through (an overlay over
	// native views). Every backend but Windows draws every canvas so; there this one is a layered
	// window: a copy of its pixels per frame and grayscale text, so set it only on an overlay.
	see_through: bool,
	// With gpu, for one that repaints all the time and fills much of the window (a game, a video):
	// its picture goes straight to the compositor, past the toolkit, in the screen's own pixels and
	// at the screen's own pace (GTK 4.22 on Wayland; elsewhere it is an ordinary gpu canvas:
	// canvas_direct). Opaque; not inside a Scroll.
	direct:     bool,
	// macOS and iOS: a Metal layer under the canvas, for a 3D view: on_draw asks canvas_metal for its frame,
	// and what it paints with the Painter lies on top. Opaque; ignored elsewhere.
	metal:      bool,
	// Android: an OpenGL ES 3 surface under the canvas, for a 3D view. Its context is current during
	// on_draw (vendor:OpenGL loaded), or none while there is no surface; what on_draw paints with the
	// Painter lies on top. Opaque; ignored elsewhere.
	gles:       bool,
	// How many times a second it animates (a canvas_redraw from inside on_draw), evenly spaced: every
	// n-th of the screen's frames, the n that comes nearest. 0: every one. canvas_set_frame_rate
	// changes it. Ignored on Windows, the web and macOS 13.
	frame_rate: f64,
}

// Where on_scroll's scroll comes from: the pointer's place over the canvas, when the platform
// reports it, and whether a touchpad (or a pen) sent it in pixels rather than a wheel in notches.
Scroll_Source :: struct {
	x, y:         f64,
	has_position: bool,
	touchpad:     bool,
}

// Points per wheel notch, for the backends whose wheel reports notches (GTK, Windows, a web page
// in line mode, Android's mouse).
SCROLL_LINE :: 40

Canvas_Handle :: Handle(Canvas_State)

@(private) Canvas_State :: struct {
	slot: Slot_Id,
	canvas: Canvas,
	scope:  ^Scope,
	ctx:    runtime.Context,
	root:   View,   // view embedded by the app
	view:   rawptr, // NVCanvasView* / NvCanvasView / GtkDrawingArea* / NVCanvas HWND
	fill:   rawptr, // Android: fill and stroke Paint global refs
	stroke: rawptr,
	scroll: Scroll_Source, // the last on_scroll's
	direct:  bool,         // Canvas.direct, where the backend does it
	scaling: bool,         // a pinch runs: on_pointer waits
	scale_from: [2]f64,    // the backend's spans when the pinch started (its own use)
	pinch:  Pinch_State,   // canvas_pinch_part's
	extra:  rawptr, // per-backend draw state (Android_Canvas / Apple_Canvas / Linux_Canvas / Windows_Canvas)
	auto:   ^Auto_Canvas, // automation: what the last draw recorded, nil while it is off
	keys:   bit_set[Key], // on_key's downs still waiting for their ups
	tips:   ^Tip_Canvas,  // the tooltip and cursor areas the last draw recorded, nil until one did
	cancelled: bool,      // the press got Cancel: its Moves and Up are dropped
	cursor: Cursor,       // canvas_set_cursor's override, .Default when none
	frame_seen, frame_last: f64, // s: the screen's last frame, and the last one drawn for (canvas_frame_due)
}

// Flutter's SystemMouseCursors: basic, click, text, grab, grabbing, resizeColumn, resizeRow, forbidden.
Cursor :: enum u8 {
	Default,
	Click,
	Text,
	Grab,
	Grabbing,
	Resize_Column,
	Resize_Row,
	Forbidden,
}

// Drawing target, valid only during `on_draw`.
Painter :: struct {
	canvas: Canvas_Handle, // the canvas being drawn: canvas_redraw(p.canvas) from on_draw animates it
	h:      ^Canvas_State,
	native: rawptr, // CGContextRef / android.graphics.Canvas / cairo_t* / GpGraphics*
	dc:     rawptr, // Windows: the HDC behind `native`
	clips:  int,    // clip_push + transform_push + alpha_push depth; what on_draw leaves pushed is popped after it
	turns:  u64,    // bit i: level i is a transform_push (levels past 64 are refused)
	alphas: u64,    // bit i: level i is an alpha_push
	alpha:  [64]f32, // an alpha_push level's alpha
}

// A pinch put together from a zoom and a rotation the platform reports as two gestures.
@(private) Pinch_State :: struct {
	scale, vscale, rotation: f64, // since the pinch's Down
	turn_from: f64,               // the rotation when the platform's rotate gesture began (its own use)
	parts: u8,                    // PINCH_ZOOM | PINCH_ROTATE running
}

canvas_create :: proc(c: Canvas, loc := #caller_location) -> Canvas_Handle {
	h := handle_new(Canvas_State, loc)
	h.canvas = c
	h.ctx = context
	g_backend.canvas_init(h)
	node_new(h.root, Node_Leaf{}) // no natural size
	scope_on_dispose(tip_canvas_dispose, h)
	auto_register(.Canvas, h, h.root)
	return handle_of(h)
}

@(private)
canvas_view :: proc(handle: Canvas_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Schedules a repaint; `on_draw` runs later from the event loop.
canvas_redraw :: proc(handle: Canvas_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_redraw", loc)
	if !ok do return
	g_backend.canvas_redraw(h)
}

// Canvas.frame_rate, from the next redraw on.
canvas_set_frame_rate :: proc(handle: Canvas_Handle, rate: f64, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_set_frame_rate", loc)
	if ok do h.canvas.frame_rate = rate
}

// For the backends, at each of the screen's frames (at `now` seconds) with a redraw waiting: whether it is its turn.
@(private)
canvas_frame_due :: proc "contextless" (h: ^Canvas_State, now: f64) -> bool {
	between := now - h.frame_seen
	h.frame_seen = now
	// The next frame would be further off. A clock that went round counts as due.
	if h.canvas.frame_rate > 0 && between >= 0 && now - h.frame_last + between * 0.45 < 1 / h.canvas.frame_rate do return false
	h.frame_last = now
	return true
}

// Whether its picture goes straight to the compositor (Canvas.direct): asked for, and possible here.
canvas_direct :: proc(handle: Canvas_Handle, loc := #caller_location) -> bool {
	h, ok := handle_get(handle, "canvas_direct", loc)
	return ok && h.direct
}

// What a canvas with `metal` draws a frame with, as the objects' pointers. nv commits `commands`
// and presents the texture once on_draw is over; end every encoder before.
Metal_Frame :: struct {
	device:        rawptr, // id<MTLDevice>
	queue:         rawptr, // id<MTLCommandQueue>, for work that is not this frame's
	commands:      rawptr, // id<MTLCommandBuffer>
	texture:       rawptr, // id<MTLTexture>: BGRA8Unorm in sRGB, a render target only
	width, height: int,    // its pixels
}

// Inside on_draw: this frame's, the same however often it is asked for. Not ok without Metal (see
// Canvas.metal) and when no texture is free: the last picture stays then.
canvas_metal :: proc(p: ^Painter) -> (f: Metal_Frame, ok: bool) {
	if p.h == nil || g_draw_mock != nil do return
	return _canvas_metal(p.h)
}

// The mouse cursor over the whole canvas, winning over auto_region's (a drag in progress: Flutter's
// full-size MouseRegion); .Default clears it. No mouse cursor on iOS and Android.
canvas_set_cursor :: proc(handle: Canvas_Handle, c: Cursor, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_set_cursor", loc)
	if !ok do return
	if h.cursor == c do return
	h.cursor = c
	if g_cursor.h == h do cursor_update()
}

// Gives the canvas the keyboard focus, as Flutter's autofocus; only a canvas with on_key takes it.
canvas_focus :: proc(handle: Canvas_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "canvas_focus", loc)
	if !ok do return
	if h.canvas.on_key != nil && scope_live(h.scope) do g_backend.canvas_focus(h)
}

// Called by the backends for a key (see Canvas.on_key); an up whose down it never reported is dropped.
@(private)
canvas_key_notify :: proc(h: ^Canvas_State, key: Key, down: bool, mods := Modifiers{}) -> bool {
	if h.canvas.on_key == nil || !scope_live(h.scope) do return false
	if down do h.keys += {key}
	else if key in h.keys do h.keys -= {key}
	else do return false
	callback_enter()
	defer callback_exit()
	was := g_modifiers
	g_modifiers = mods
	defer g_modifiers = was
	callback_in(h.slot, "on_key")
	return h.canvas.on_key(h.canvas.user, key, down)
}

// Called by the backends when the canvas lost the focus: the keys still down go up.
@(private)
canvas_key_blur :: proc(h: ^Canvas_State) {
	keys := h.keys
	for k in keys do canvas_key_notify(h, k, false)
}

// Draws `draw` into a `width` × `height` image (a unit a pixel, origin top left) and returns RGBA
// bytes (straight alpha, rows top down) in `allocator`; nil on failure. The background
// is transparent, but opaque black on Windows. UI thread only, outside any on_draw.
render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, allocator := context.allocator) -> []u8 {
	if width <= 0 || height <= 0 || draw == nil do return nil
	out, err := make([]u8, width * height * 4, allocator)
	if err != nil do return nil
	if !g_backend.render_offscreen(width, height, draw, user, out) {
		delete(out, allocator)
		return nil
	}
	return out
}

// The backends' offscreen draw: `draw` with what it left pushed popped after it.
@(private)
offscreen_draw :: proc(p: ^Painter, draw: proc(user: rawptr, p: ^Painter), user: rawptr) {
	draw(user, p)
	painter_pop_all(p)
}

// Premultiplied pixels to straight alpha, in place.
@(private)
offscreen_unpremultiply :: proc "contextless" (px: []u8) {
	for i := 0; i + 3 < len(px); i += 4 {
		a := u32(px[i + 3])
		if a == 255 || a == 0 do continue
		px[i]     = u8(min(255, (u32(px[i]) * 255 + a / 2) / a))
		px[i + 1] = u8(min(255, (u32(px[i + 1]) * 255 + a / 2) / a))
		px[i + 2] = u8(min(255, (u32(px[i + 2]) * 255 + a / 2) / a))
	}
}

fill_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	if g_draw_mock != nil {
		g_draw_mock("fill_rect %v %v %v %v", x, y, w, h)
		return
	}
	_fill_rect(p, x, y, w, h, color)
}

stroke_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64 = 1) {
	if g_draw_mock != nil {
		g_draw_mock("stroke_rect %v %v %v %v %v", x, y, w, h, width)
		return
	}
	_stroke_rect(p, x, y, w, h, color, width)
}

draw_line :: proc(p: ^Painter, x0, y0, x1, y1: f64, color: Color, width: f64 = 1) {
	if g_draw_mock != nil {
		g_draw_mock("draw_line %v %v %v %v %v", x0, y0, x1, y1, width)
		return
	}
	_draw_line(p, x0, y0, x1, y1, color, width)
}

// Separate segments {x0, y0, x1, y1} in one color and width, each as draw_line draws it (a dashed
// grid). The Linux GPU canvas, CoreGraphics and the web stroke them as one path: a stroke per segment is slow.
// There a translucent colour is drawn once where segments cross (twice with separate draw_lines).
draw_lines :: proc(p: ^Painter, segments: [][4]f64, color: Color, width: f64 = 1) {
	if g_draw_mock != nil {
		g_draw_mock("draw_lines %d %v", len(segments), width)
		return
	}
	when ODIN_OS == .Linux && ODIN_PLATFORM_SUBTARGET != .Android {
		if _draw_lines_gpu(p, segments, color, width) do return
	} else when ODIN_OS == .Darwin {
		_draw_lines_cg(p, segments, color, width)
		return
	} else when ODIN_OS == .JS {
		_draw_lines_web(p, segments, color, width)
		return
	}
	for s in segments do _draw_line(p, s[0], s[1], s[2], s[3], color, width)
}

// The ellipse inscribed in the rect.
fill_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	if g_draw_mock != nil {
		g_draw_mock("fill_ellipse %v %v %v %v", x, y, w, h)
		return
	}
	_fill_ellipse(p, x, y, w, h, color)
}

stroke_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64 = 1) {
	if g_draw_mock != nil {
		g_draw_mock("stroke_ellipse %v %v %v %v %v", x, y, w, h, width)
		return
	}
	_stroke_ellipse(p, x, y, w, h, color, width)
}

// An arc of the circle around (cx, cy). Angles are in degrees: 0 is 3 o'clock and they grow
// clockwise on screen, as in Flutter's drawArc; the ends are butt.
stroke_arc :: proc(p: ^Painter, cx, cy, radius, start, sweep: f64, color: Color, width: f64 = 1) {
	if g_draw_mock != nil {
		g_draw_mock("stroke_arc %v %v %v %v %v %v", cx, cy, radius, start, sweep, width)
		return
	}
	_stroke_arc(p, cx, cy, radius, start, sweep, color, width)
}

// One line of text in the system font, or in `style.font`; (x, y) is the top-left of its line box. `style` is over
// the theme's body style; a size of 0 is 15, a color of 0 is the palette's text color. The weight
// is left to the backend: `.Default` is regular for the system font and a loaded face's own.
draw_text :: proc(p: ^Painter, text: string, x, y: f64, style: Text_Style = {}) {
	s := text_style_merge(style, g_theme.body)
	if s.size <= 0 do s.size = 15
	if s.color.a == 0 do s.color = theme_palette().text
	if g_auto.canvas != nil do auto_text(p, text, x, y, s)
	if g_draw_mock != nil {
		g_draw_mock("draw_text %s %v %v", text, x, y)
		return
	}
	_draw_text(p, text, x, y, s)
}

// draw_text turned by `angle` radians about (x, y), the top-left of its line box: clockwise on
// screen for a positive angle, as Flutter's canvas.rotate, so -π/2 reads bottom to top.
draw_text_rotated :: proc(p: ^Painter, text: string, x, y, angle: f64, style: Text_Style = {}) {
	s := text_style_merge(style, g_theme.body)
	if s.size <= 0 do s.size = 15
	if s.color.a == 0 do s.color = theme_palette().text
	if g_auto.canvas != nil do auto_text(p, text, x, y, s, angle)
	if g_draw_mock != nil {
		g_draw_mock("draw_text_rotated %s %v %v %v", text, x, y, angle)
		return
	}
	_draw_text_rotated(p, text, x, y, angle, s)
}

// The size `draw_text` gives `text` in the same style: its advance width and the height of its
// line box (from the top-left draw_text takes to the bottom of the descent), in points. Only
// inside `on_draw`, like the draw procs.
measure_text :: proc(p: ^Painter, text: string, style: Text_Style = {}) -> (width, height: f64) {
	s := text_style_merge(style, g_theme.body)
	if s.size <= 0 do s.size = 15
	if g_draw_mock != nil do return headless_text_size(text, s)
	return _measure_text(p, text, s)
}

// The tests' and the headless tester's metrics: 8 per byte plus the spacing per character, the
// line box the size (ascent 0.8 of it) or the line height.
@(private)
headless_text_size :: proc(text: string, s: Text_Style) -> (width, height: f64) {
	_, height = text_line_box(s.size * 0.8, s.size * 0.2, s)
	return f64(len(text)) * 8 + s.letter_spacing * f64(strings.rune_count(text)), height
}

// What measure_text gives inside a draw, anywhere on the main thread: a box's size before its
// canvas draws. Not cached; the app keeps what it needs. GTK: a cairo canvas's metrics (a `gpu`
// one's nanovg font may differ by a fraction).
text_size :: proc(text: string, style: Text_Style = {}) -> (width, height: f64) {
	s := text_style_merge(style, g_theme.body)
	if s.size <= 0 do s.size = 15
	return g_backend.text_size(text, s)
}

// Where the scroll on_scroll is reporting comes from (valid during on_scroll).
canvas_scroll_source :: proc(handle: Canvas_Handle, loc := #caller_location) -> Scroll_Source {
	h, ok := handle_get(handle, "canvas_scroll_source", loc)
	if !ok do return {}
	return h.scroll
}

// Called by the backends for the wheel / touchpad (see Canvas.on_scroll); `source` as far as the
// platform tells.
@(private)
canvas_scroll_notify :: proc(h: ^Canvas_State, dx, dy: f64, source := Scroll_Source{}, mods := Modifiers{}) {
	if (dx == 0 && dy == 0) || !scope_live(h.scope) do return
	tip_hover_block(h)
	if h.canvas.on_scroll == nil do return
	callback_enter()
	defer callback_exit()
	h.scroll = source
	was := g_modifiers
	g_modifiers = mods
	defer g_modifiers = was
	callback_in(h.slot, "on_scroll")
	h.canvas.on_scroll(h.canvas.user, dx, dy)
}

// Called by the backends for a pinch (see Canvas.on_scale): Down sets `scaling`, which holds the
// pointer back until the Up.
@(private)
canvas_scale_notify :: proc(h: ^Canvas_State, kind: Pointer, scale, vscale, fx, fy: f64, mods := Modifiers{}, rotation: f64 = 0) {
	if h.canvas.on_scale == nil || !scope_live(h.scope) do return
	if kind == .Down {
		h.scaling = true
		if g_tip.press == h do g_tip.press = nil
	} else if !h.scaling do return
	if kind == .Up || kind == .Cancel do h.scaling = false
	callback_enter()
	defer callback_exit()
	was := g_modifiers
	g_modifiers = mods
	defer g_modifiers = was
	callback_in(h.slot, "on_scale")
	h.canvas.on_scale(h.canvas.user, kind, scale, vscale, fx, fy, rotation)
}

@(private) PINCH_ZOOM   :: u8(1)
@(private) PINCH_ROTATE :: u8(2)

// For the platforms that report the zoom and the rotation as two gestures (macOS, iOS, GTK,
// Windows): `part` began (Down), changed (Move, after the backend set h.pinch's value) or ended
// (Up). The pinch is Down with the first part, moves with either and is Up with the last.
@(private)
canvas_pinch_part :: proc(h: ^Canvas_State, part: u8, kind: Pointer, fx, fy: f64, mods := Modifiers{}) {
	s := &h.pinch
	switch kind {
	case .Down:
		if s.parts & part != 0 do return
		if s.parts == 0 {
			s.scale, s.vscale, s.rotation = 1, 1, 0
			s.parts = part
			canvas_scale_notify(h, .Down, 1, 1, fx, fy, mods)
			return
		}
		s.parts |= part
	case .Move:
		if s.parts & part == 0 do return
		canvas_scale_notify(h, .Move, s.scale, s.vscale, fx, fy, mods, s.rotation)
	case .Up, .Cancel:
		if s.parts & part == 0 do return
		s.parts &~= part
		if s.parts == 0 do canvas_scale_notify(h, .Up, s.scale, s.vscale, fx, fy, mods, s.rotation)
	}
}

// Called by the backends on repaint; `native` / `dc` as in Painter.
@(private)
canvas_draw_notify :: proc(h: ^Canvas_State, native: rawptr, width, height: f64, dc: rawptr = nil) {
	if h.canvas.on_draw == nil || !scope_live(h.scope) do return // a sliding page's canvas stays as it was drawn
	callback_enter()
	defer callback_exit()
	p := Painter{canvas = handle_of(h), h = h, native = native, dc = dc}
	tracking := tip_draw_begin(h, width, height)
	rec := g_auto.on && auto_draw_begin(h)
	{
		callback_in(h.slot, "on_draw")
		h.canvas.on_draw(h.canvas.user, &p, width, height)
	}
	painter_pop_all(&p)
	if rec do g_auto.canvas = nil
	tip_draw_end(h, tracking)
}

// No pointer, scroll, pinch or key: not a pointer target, what is under it gets the press.
@(private)
canvas_passive :: proc "contextless" (c: Canvas) -> bool {
	return c.on_pointer == nil && c.on_scroll == nil && c.on_scale == nil && c.on_key == nil
}

// Called by the backends for a press (see Pointer); `touch`: a finger's, which can long-press a
// tooltip. A Cancelled press's Moves and Up are dropped.
@(private)
canvas_pointer_notify :: proc(h: ^Canvas_State, kind: Pointer, x, y: f64, mods := Modifiers{}, touch := TOUCH_POINTER) {
	if !scope_live(h.scope) do return
	tip_pointer(h, kind, x, y, touch)
	if h.cancelled {
		if kind != .Down {
			if kind != .Move do h.cancelled = false
			return
		}
		h.cancelled = false
	}
	canvas_pointer_deliver(h, kind, x, y, mods)
}

@(private)
canvas_pointer_deliver :: proc(h: ^Canvas_State, kind: Pointer, x, y: f64, mods: Modifiers) {
	if h.canvas.on_pointer == nil || h.scaling do return
	callback_enter()
	defer callback_exit()
	was := g_modifiers
	g_modifiers = mods
	defer g_modifiers = was
	callback_in(h.slot, "on_pointer")
	h.canvas.on_pointer(h.canvas.user, kind, x, y)
}

// Draws `b` stretched over the rect; `smooth` false samples the nearest pixel; `alpha` (0..1)
// fades it.
draw_image :: proc(p: ^Painter, b: ^Bitmap, x, y, w, h: f64, smooth := true, alpha: f64 = 1) {
	if b == nil || alpha <= 0 do return
	if g_draw_mock != nil {
		if alpha < 1 do g_draw_mock("draw_image %v %v %v %v %v", x, y, w, h, alpha)
		else do g_draw_mock("draw_image %v %v %v %v", x, y, w, h)
		return
	}
	_draw_image(p, b, x, y, w, h, smooth, f32(min(alpha, 1)))
}

// A data trace (a recorder's line): stroke_polyline, except on Linux, whose GPU canvas draws its
// segments as antialiased quads with square ends and no joins and whose cairo strokes it in runs,
// and on Apple, whose joins are bevelled: all far cheaper for dense data.
stroke_trace :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64 = 1) {
	when ODIN_OS == .Linux && ODIN_PLATFORM_SUBTARGET != .Android {
		if len(points) >= 2 && g_draw_mock == nil {
			_stroke_trace_linux(p, points, color, width)
			return
		}
	}
	when ODIN_OS == .Darwin {
		if len(points) >= 2 && g_draw_mock == nil {
			_stroke_trace_cg(p, points, color, width)
			return
		}
	}
	stroke_polyline(p, points, color, width)
}

// One stroked path through `points`: round joins, butt ends. Fewer than two points draw nothing.
stroke_polyline :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64 = 1) {
	if len(points) < 2 do return
	if g_draw_mock != nil {
		g_draw_mock("stroke_polyline %d %v", len(points), width)
		return
	}
	_stroke_polyline(p, points, color, width)
}

// The closed polygon through `points`, filled (non-zero rule, antialiased). Fewer than three points
// draw nothing.
fill_polygon :: proc(p: ^Painter, points: [][2]f64, color: Color) {
	if len(points) < 3 do return
	if g_draw_mock != nil {
		g_draw_mock("fill_polygon %d", len(points))
		return
	}
	_fill_polygon(p, points, color)
}

// Clips what is drawn next to the rect, inside any clip already pushed, until the matching
// clip_pop; what on_draw leaves pushed is popped after it. Inside a transform_push the rect turns
// with it (on Windows it clips to the turned rect's bounding box).
clip_push :: proc(p: ^Painter, x, y, w, h: f64) {
	if p.clips >= 64 do return
	p.clips += 1
	p.turns &~= 1 << uint(p.clips - 1)
	p.alphas &~= 1 << uint(p.clips - 1)
	if g_frames.h != nil do frame_push_clip(p, x, y, w, h)
	if g_draw_mock != nil {
		g_draw_mock("clip_push %v %v %v %v", x, y, w, h)
		return
	}
	_clip_push(p, x, y, w, h)
}

// Ends the innermost clip_push; without one (or with another kind of push inside it) it does nothing.
clip_pop :: proc(p: ^Painter) {
	if painter_top(p) != .Clip do return
	p.clips -= 1
	if g_draw_mock != nil {
		g_draw_mock("clip_pop")
		return
	}
	_clip_pop(p)
}

// Turns what is drawn next by `angle` radians about (cx, cy), clockwise on screen for a positive
// angle (as draw_text_rotated), then scales it by (sx, sy) about the same point (-1 flips), until
// the matching transform_pop. It nests with the clips (each pops in reverse order of the pushes);
// what on_draw leaves pushed is popped after it. At most 64 levels of both.
transform_push :: proc(p: ^Painter, cx, cy, angle: f64, sx: f64 = 1, sy: f64 = 1) {
	if p.clips >= 64 do return
	p.clips += 1
	p.turns |= 1 << uint(p.clips - 1)
	p.alphas &~= 1 << uint(p.clips - 1)
	if g_frames.h != nil do frame_push_turn(p, cx, cy, angle, sx, sy)
	if g_draw_mock != nil {
		if sx == 1 && sy == 1 do g_draw_mock("transform_push %v %v %v", cx, cy, angle)
		else do g_draw_mock("transform_push %v %v %v %v %v", cx, cy, angle, sx, sy)
		return
	}
	_transform_push(p, cx, cy, angle, sx, sy)
}

// Ends the innermost transform_push; without one (or with another kind of push inside it) it does nothing.
transform_pop :: proc(p: ^Painter) {
	if painter_top(p) != .Turn do return
	p.clips -= 1
	if g_draw_mock != nil {
		g_draw_mock("transform_pop")
		return
	}
	_transform_pop(p)
}

// Draws what follows as one layer, composited at `alpha` (0..1, times any alpha_push outside it)
// by the matching alpha_pop, so overlapping shapes inside it don't show through each other (the
// web fades each shape instead). It nests with the clips and transforms like them.
alpha_push :: proc(p: ^Painter, alpha: f64) {
	if p.clips >= 64 do return
	a := f32(clamp(alpha, 0, 1))
	p.clips += 1
	p.turns &~= 1 << uint(p.clips - 1)
	p.alphas |= 1 << uint(p.clips - 1)
	p.alpha[p.clips - 1] = a
	if g_frames.h != nil do frame_push_alpha(p)
	if g_draw_mock != nil {
		g_draw_mock("alpha_push %v", a)
		return
	}
	_alpha_push(p, a)
}

// Ends the innermost alpha_push; without one (or with another kind of push inside it) it does nothing.
alpha_pop :: proc(p: ^Painter) {
	if painter_top(p) != .Alpha do return
	p.clips -= 1
	p.alphas &~= 1 << uint(p.clips)
	if g_draw_mock != nil {
		g_draw_mock("alpha_pop")
		return
	}
	_alpha_pop(p, p.alpha[p.clips])
}

@(private) Painter_Level :: enum { None, Clip, Turn, Alpha }

@(private)
painter_top :: proc "contextless" (p: ^Painter) -> Painter_Level {
	if p.clips <= 0 do return .None
	bit := u64(1) << uint(p.clips - 1)
	if p.turns & bit != 0 do return .Turn
	if p.alphas & bit != 0 do return .Alpha
	return .Clip
}

// Pops whatever a draw left pushed.
@(private)
painter_pop_all :: proc(p: ^Painter) {
	for p.clips > 0 {
		switch painter_top(p) {
		case .Turn:  transform_pop(p)
		case .Alpha: alpha_pop(p)
		case .Clip, .None: clip_pop(p)
		}
	}
}

// The draw procs' stand-in: the tests' draw log (mock_test.odin), the widget tester's no-op
// (tester_backend.odin); nil in an app, where the draw procs go to the backend.
@(private) g_draw_mock: proc(format: string, args: ..any)

// A decoded image in memory, drawn by Image widgets and `draw_image`. Reference counted:
// `bitmap_free` drops the caller's reference, and a widget showing the bitmap holds its own, so
// the app can free a bitmap right after handing it to a widget.
Bitmap :: struct {
	native:        rawptr, // CGImageRef / android.graphics.Bitmap global ref / cairo_surface_t* / GpBitmap*
	extra:         rawptr, // Windows: the IStream GDI+ decodes from lazily
	width:         int,    // px: the pixels kept
	height:        int,
	source_width:  int,    // the image's own size, for layout, when bitmap_from_bytes' max_px kept fewer pixels (0: width × height)
	source_height: int,
	refs:          int,
	rgba:          bool,   // made from pixels (bitmap_from_rgba): bitmap_set_rgba can replace them
	version:       u64,    // the pixels' stamp: new for every bitmap and every bitmap_set_rgba, never reused
}

@(private) g_bitmap_version: u64

@(private)
bitmap_stamp :: proc(b: ^Bitmap) {
	g_bitmap_version += 1
	b.version = g_bitmap_version
}

// Decodes PNG or JPEG bytes with the platform's decoder; nil if they are not an image. `data` is
// not kept. With `max_px`, an image whose longer side is past it is kept scaled down to it (aspect
// kept), so it holds max_px² · 4 bytes at most; the full decode is freed at once. On the web the
// browser holds the pixels and `max_px` is ignored.
bitmap_from_bytes :: proc(data: []u8, max_px := 0) -> ^Bitmap {
	if len(data) == 0 do return nil
	b := new(Bitmap)
	b.refs = 1
	if !g_backend.bitmap_decode(b, data) {
		free(b)
		return nil
	}
	if w, h, scale := bitmap_fit(b.width, b.height, max_px); scale {
		// A failed scale keeps the full image.
		if g_backend.bitmap_scale(b, w, h) do b.source_width, b.source_height, b.width, b.height = b.width, b.height, w, h
	}
	bitmap_stamp(b)
	return b
}

// The image's own size, as layout takes it (bitmap_from_bytes' max_px may have kept fewer pixels).
bitmap_size :: proc "contextless" (b: ^Bitmap) -> (w, h: int) {
	if b.source_width > 0 && b.source_height > 0 do return b.source_width, b.source_height
	return b.width, b.height
}

// The size an image of `width` × `height` is kept at under `max_px` (0: any), and whether that is
// smaller.
bitmap_fit :: proc(width, height, max_px: int) -> (w, h: int, smaller: bool) {
	side := max(width, height)
	if max_px <= 0 || side <= max_px do return width, height, false
	s := f64(max_px) / f64(side)
	return max(1, int(f64(width) * s + 0.5)), max(1, int(f64(height) * s + 0.5)), true
}

// Loads an image file. A relative path names one of the app's assets: `app/assets/`, which the
// build scripts copy next to the executable (desktop), into the app bundle (iOS) or into the APK.
// `max_px` as bitmap_from_bytes takes it.
bitmap_from_file :: proc(path: string, max_px := 0) -> ^Bitmap {
	return bitmap_from_bytes(g_backend.asset_read(path, context.temp_allocator), max_px)
}

// A bitmap of `width` × `height` pixels: RGBA8 with straight alpha, rows top-down, `width * 4`
// bytes each. nil for an empty size or too few bytes. The pixels are copied, not kept.
bitmap_from_rgba :: proc(width, height: int, pixels: []u8) -> ^Bitmap {
	if width <= 0 || height <= 0 || len(pixels) < width * height * 4 do return nil
	b := new(Bitmap)
	b^ = {width = width, height = height, refs = 1, rgba = true}
	if !g_backend.bitmap_rgba(b, pixels[:width * height * 4]) {
		free(b)
		return nil
	}
	bitmap_stamp(b)
	return b
}

// Replaces the pixels of a bitmap from bitmap_from_rgba, in place, with as many (same layout,
// copied). False for a decoded bitmap or another size: make a new one then. Canvases draw the new
// pixels on their next draw (canvas_redraw); an Image widget needs image_set_bitmap again.
bitmap_set_rgba :: proc(b: ^Bitmap, pixels: []u8) -> bool {
	if b == nil || !b.rgba || len(pixels) != b.width * b.height * 4 do return false
	if !g_backend.bitmap_rgba(b, pixels) do return false
	bitmap_stamp(b)
	return true
}

// Reads one of the app's assets whole (a relative path, as for bitmap_from_file) or a file by its
// absolute path where there is a file system; false when there is none (an empty file may read as
// none too).
asset_read :: proc(path: string, allocator := context.allocator) -> ([]u8, bool) {
	data := g_backend.asset_read(path, allocator)
	return data, data != nil
}

// Downloads and decodes an image in the background. `on_load` runs later on the UI thread with
// the bitmap, which the caller then owns, or nil if the download or the decode failed. On the web
// an <img> loads it, so a server without CORS headers works (http_get's fetch() needs them).
// `max_px` as bitmap_from_bytes takes it.
bitmap_fetch :: proc(url: string, on_load: proc(user: rawptr, b: ^Bitmap), user: rawptr, max_px := 0, loc := #caller_location) {
	f := new(Fetch, nv_heap())
	f^ = {url = strings.clone(url, nv_heap()), user_agent = strings.clone("nv", nv_heap()), on_load = on_load, user = user, max_px = max_px, ctx = context, site = app_site(loc)}
	g_backend.fetch_start(f)
}

// An HTTP(S) GET, in the background on a thread of its own (a Java one on Android, fetch() on the
// web). Redirects are followed.
Http_Get :: struct {
	url:        string,
	user_agent: string, // the User-Agent header ("" the platform's; the web always sends the browser's)
	timeout_ms: int,    // the whole request; 0 the platform's default. The connect is at most 5 s
	// Runs later on the UI thread: the response's status and body, or status 0 without a response
	// (a transport failure, the timeout). `data` is valid only during the call. A response that
	// is not HTTP's (a file: URL) counts as 200.
	on_done:    proc(user: rawptr, status: int, data: []u8),
	user:       rawptr,
}

http_get :: proc(r: Http_Get, loc := #caller_location) {
	http_request({url = r.url, user_agent = r.user_agent, timeout_ms = r.timeout_ms, on_done = r.on_done, user = r.user}, loc)
}

// One request header.
Http_Header :: struct {
	name, value: string,
}

// Any HTTP(S) request, as http_get runs it: `method` ("" = GET), `headers` and `body` are sent
// as given (copied). A header's name or value must not hold a line break.
Http_Request :: struct {
	method:     string,
	url:        string,
	headers:    []Http_Header,
	body:       []u8,
	user_agent: string, // as Http_Get's
	timeout_ms: int,
	cookies:    bool, // the web: the site's cookies go to another origin and come back (fetch's credentials "include")
	on_done:    proc(user: rawptr, status: int, data: []u8),
	user:       rawptr,
}

http_request :: proc(r: Http_Request, loc := #caller_location) {
	heap := nv_heap()
	f := new(Fetch, heap)
	f^ = {url = strings.clone(r.url, heap), user_agent = strings.clone(r.user_agent, heap), timeout_ms = r.timeout_ms,
		method = strings.clone(r.method != "" ? r.method : "GET", heap), headers = http_headers_text(r.headers, heap),
		body = len(r.body) > 0 ? slice.clone(r.body, heap) : nil, cookies = r.cookies,
		on_done = r.on_done, user = r.user, ctx = context, site = app_site(loc)}
	g_backend.fetch_start(f)
}

// The headers as "Name: value" lines, each ended by "\n" (the backends split them there).
@(private)
http_headers_text :: proc(headers: []Http_Header, allocator: runtime.Allocator) -> string {
	b := strings.builder_make(allocator)
	for h in headers {
		assert(strings.index_any(h.name, "\r\n:") < 0 && strings.index_any(h.value, "\r\n") < 0, "nv.http_request: a header with a line break")
		strings.write_string(&b, h.name)
		strings.write_string(&b, ": ")
		strings.write_string(&b, h.value)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// An http(s) URL's parts for InternetConnect / HttpOpenRequest: the host, the port (the scheme's
// unless given) and the path with its query ("/" when none).
@(private)
url_split :: proc(url: string) -> (secure: bool, host: string, port: u16, object: string, ok: bool) {
	rest: string
	switch {
	case strings.has_prefix(url, "https://"):
		secure, rest, port = true, url[len("https://"):], 443
	case strings.has_prefix(url, "http://"):
		rest, port = url[len("http://"):], 80
	case:
		return
	}
	end := strings.index_any(rest, "/?#")
	authority := end < 0 ? rest : rest[:end]
	object = end < 0 ? "/" : rest[end:]
	if strings.has_prefix(object, "?") do object = strings.concatenate({"/", object}, context.temp_allocator)
	if i := strings.index_byte(object, '#'); i >= 0 do object = object[:i]
	host = authority
	if i := strings.last_index_byte(authority, ':'); i >= 0 && !strings.has_suffix(authority, "]") {
		n, n_ok := strconv.parse_uint(authority[i + 1:], 10)
		if !n_ok || n == 0 || n > 65535 do return
		host, port = authority[:i], u16(n)
	}
	return secure, host, port, object, host != ""
}

// The next "Name: value" line of `Fetch.headers` (`for name, value in http_header_next(&rest)`).
@(private)
http_header_next :: proc(rest: ^string) -> (name, value: string, ok: bool) {
	line, _, after := strings.partition(rest^, "\n")
	if line == "" do return "", "", false
	rest^ = after
	n, _, v := strings.partition(line, ": ")
	return n, v, true
}

// Opens `url` in the system's browser (or the app registered for it). False when the platform
// refused it at once (the web can't tell: a new tab without an opener).
open_url :: proc(url: string) -> bool {
	return g_backend.open_url(url)
}

// The web's address and history (elsewhere "/" and nothing): a page's path names what to show,
// and the browser's Back and Forward move between the app's own entries as between pages.

// The address's path ("/novica/abc"): what a link opened.
url_path :: proc(allocator := context.allocator) -> string {
	when ODIN_OS == .JS {
		return web_url_path(allocator)
	} else {
		return strings.clone("/", allocator)
	}
}

// The address bar shows `path`; with `push` as a new entry of the browser's history, which Back
// leaves for the one before (set_url_handler). A reload asks the server for `path`: it has to send
// the page (nvbuild's does for a path with no extension), with `<base href="/">` below the root.
url_set :: proc(path: string, push := false) {
	when ODIN_OS == .JS do js_url_set(path, b32(push))
}

// The browser's Back, from an entry url_set pushed that the app leaves itself (a search its own
// button closed), without the url handler; nothing on the page's first entry.
url_back :: proc() {
	when ODIN_OS == .JS do js_url_back()
}

// Back or Forward moved between the entries url_set made for the page on top: `path` is the one
// shown now. Not called for a page's push or pop (Back pops the page), nor while a modal dialog or
// an open drawer takes it, as Back (the entry is put back). nil clears it.
set_url_handler :: proc(handler: proc(user: rawptr, path: string), user: rawptr) {
	g_url = {handler, user}
}

@(private) g_url: struct {
	handler: proc(user: rawptr, path: string),
	user:    rawptr,
}

// Opens the system's settings page of this app (iOS: the Settings app's; Android: App info, where
// its permissions are). False where there is none (the desktops, the web) or it was refused.
open_app_settings :: proc() -> bool {
	return g_backend.open_settings(nil)
}

// Android: starts the first of the settings screens `actions` (Intent actions, such as
// "android.settings.TETHER_SETTINGS") the system has. False elsewhere, or when none answers.
android_open_settings :: proc(actions: []string) -> bool {
	if len(actions) == 0 do return false
	return g_backend.open_settings(actions)
}

// Puts `text` on the system clipboard. False when the platform refused it (the web: no clipboard
// API; a later refusal goes unseen).
clipboard_set_text :: proc(text: string) -> bool {
	return g_backend.clipboard_set(text)
}

// Ends the app as the user closing it would, so the quit handler runs: the window closes (Linux,
// Windows), NSApp terminates (macOS), the Activity finishes (Android). iOS has no quit: the
// handler runs and the process exits (App Review rejects an app that quits itself). Nothing on the web.
quit :: proc() {
	g_backend.quit()
}

// Called once, on the UI thread, when the app is about to end: its window closed (Linux, Windows,
// macOS), the system terminates it (iOS), or its Activity finishes (Android). The app's last chance
// to write state; it must not block for long. Never on the web.
set_quit_handler :: proc(handler: proc(user: rawptr), user: rawptr) {
	g_quit = {handler = handler, user = user}
}

@(private) g_quit: struct {
	handler: proc(user: rawptr),
	user:    rawptr,
	done:    bool,
}

// The backends' quit point (see set_quit_handler); later calls do nothing.
@(private)
quit_notify :: proc() {
	if g_quit.done || g_quit.handler == nil do return
	g_quit.done = true
	callback_enter()
	defer callback_exit()
	callback_in_other("quit handler", "")
	g_quit.handler(g_quit.user)
}

// The desktop window's content size (macOS, GTK, Windows), in points / logical pixels; iOS, Android
// and the web have none. Before run: the size it opens at (400 × 600 when unset), kept within the
// screen's work area on macOS and Windows.
window_set_size :: proc(width, height: f64) {
	g_window.width, g_window.height = width, height
}

// Called on the UI thread after the window's content size changed (each step of a live resize, a
// zoom or full screen; not a minimize), with the new size. Desktops only.
set_window_size_handler :: proc(handler: proc(user: rawptr, width, height: f64), user: rawptr) {
	g_window.handler, g_window.user = handler, user
}

// How the desktop window covers the screen. Kiosk: maximized and undecorated, the bar atop the
// content (unlike fullscreen, it leaves labwc's on-screen keyboard above it).
Window_Mode :: enum {
	Normal,
	Fullscreen,
	Kiosk,
}

// Before run; Linux only (the others ignore it). NV_FULLSCREEN=1 makes a Normal one Fullscreen.
window_set_mode :: proc(mode: Window_Mode) {
	g_window.mode = mode
}

// The app's id (reverse DNS), before run; Linux only: the GtkApplication's id (not unique: a second
// instance runs too) and the Wayland app id that compositors' window rules match. Copied.
set_app_id :: proc(id: string) {
	delete(g_app_id)
	g_app_id = strings.clone(id)
}

@(private) g_app_id: string

@(private) g_window: struct {
	mode:          Window_Mode,
	width, height: f64, // the size to open at
	handler:       proc(user: rawptr, width, height: f64),
	user:          rawptr,
	last:          [2]f64,
}

// The size the backends open the window at.
@(private)
window_initial_size :: proc() -> (width, height: f64) {
	if g_window.width < 1 || g_window.height < 1 do return 400, 600
	return g_window.width, g_window.height
}

// The backends' resize point (see set_window_size_handler); repeats of one size are dropped.
@(private)
window_size_notify :: proc(width, height: f64) {
	if width < 1 || height < 1 || g_window.last == {width, height} do return
	g_window.last = {width, height}
	if g_window.handler == nil do return
	callback_enter()
	defer callback_exit()
	callback_in_other("window size handler", "")
	g_window.handler(g_window.user, width, height)
}

// Points the soft keyboard covers at the pages' bottom (0 while hidden); the pages end above it,
// so their layout runs again on a change. iOS; 0 elsewhere.
keyboard_inset :: proc() -> f64 {
	return g_keyboard_inset
}

@(private) g_keyboard_inset: f64

// The backends' keyboard point; call it before the layout the change starts.
@(private)
keyboard_notify :: proc "contextless" (inset: f64) {
	g_keyboard_inset = inset
}

// Android: hides the status and navigation bars, an edge swipe shows them for a moment (Flutter's
// SystemUiMode.immersiveSticky); iOS: hides the status bar and lets the home indicator fade. false
// shows them again. Nothing elsewhere. Callable any time; before `run` it applies once the window shows.
window_set_immersive :: proc(on: bool) {
	g_immersive = on
	g_backend.immersive_changed()
}

@(private) g_immersive: bool

// Where the app stands with the system, after Flutter's AppLifecycleState (its `hidden` is the step
// into Paused or out of it, so it has no state of its own).
App_State :: enum {
	Resumed,  // shown and taking input
	Inactive, // shown without input (a call, the app switcher), or on its way in or out
	Paused,   // in the background: the system may suspend the process at any time
	Detached, // Android: the Activity finished (Back on the root page); the process may live on
}

// Called on the UI thread at every change on iOS (the scene's activation and background notices)
// and Android (the Activity's onStart / onResume / onPause / onStop, and onDestroy when it
// finishes, before the quit handler). Never on desktops or the web: their hidden windows keep running.
set_lifecycle_handler :: proc(handler: proc(user: rawptr, state: App_State), user: rawptr) {
	g_lifecycle = {handler = handler, user = user}
}

@(private) g_lifecycle: struct {
	handler: proc(user: rawptr, state: App_State),
	user:    rawptr,
}

// The backends' lifecycle point (see set_lifecycle_handler).
@(private)
lifecycle_notify :: proc(state: App_State) {
	if g_lifecycle.handler == nil do return
	callback_enter()
	defer callback_exit()
	callback_in_other("lifecycle handler", "")
	g_lifecycle.handler(g_lifecycle.user, state)
}

// Called on the UI thread with each file to open (macOS open events, Windows send_open_file).
// Paths that arrive before a handler is set wait for it; command-line paths are in os.args.
set_open_files_handler :: proc(handler: proc(user: rawptr, path: string), user: rawptr) {
	g_open_files.handler, g_open_files.user = handler, user
	if handler != nil && len(g_open_files.waiting) > 0 && g_main_ctx.allocator.procedure != nil do post_main_as(open_files_flush, nil, "")
}

// Hands `path` to a running instance of this executable: Windows only, false elsewhere.
send_open_file :: proc(path: string) -> bool {
	return _send_open_file(path)
}

@(private) g_open_files: struct {
	handler: proc(user: rawptr, path: string),
	user:    rawptr,
	waiting: [dynamic]string, // nv_heap, waiting for a handler
}

// The backends' open point (see set_open_files_handler): `path` is copied.
@(private)
open_files_notify :: proc(path: string) {
	if path == "" do return
	if g_open_files.waiting == nil do g_open_files.waiting = make([dynamic]string, nv_heap())
	append(&g_open_files.waiting, strings.clone(path, nv_heap()))
	if g_open_files.handler != nil && g_main_ctx.allocator.procedure != nil do post_main_as(open_files_flush, nil, "")
}

@(private)
open_files_flush :: proc(_: rawptr) {
	if g_open_files.handler == nil do return
	callback_enter()
	defer callback_exit()
	callback_in_other("open files handler", "")
	for len(g_open_files.waiting) > 0 {
		path := g_open_files.waiting[0]
		ordered_remove(&g_open_files.waiting, 0)
		g_open_files.handler(g_open_files.user, path)
		delete(path, nv_heap())
	}
}

bitmap_free :: proc(b: ^Bitmap) {
	if b == nil do return
	b.refs -= 1
	if b.refs > 0 do return
	g_backend.bitmap_free(b)
	free(b)
}

@(private)
bitmap_retain :: proc(b: ^Bitmap) -> ^Bitmap {
	if b != nil do b.refs += 1
	return b
}

// A loaded font face, for `Text_Style.font` (widgets, the theme and `draw_text`). Reference counted like
// Bitmap: `font_free` drops the caller's reference and every widget using the font holds its own,
// so the app can free a font right after handing it over. Each Font is one face: load a bold file
// for bold text.
Font :: struct {
	native: rawptr, // CGFontRef / android.graphics.Typeface global ref / unused (fontconfig) / AddFontMemResourceEx handle
	extra:  rawptr, // Windows: the sized HFONT cache
	family: string, // the face's family name, from its `name` table; Linux and Windows select it by this
	weight: int,    // the face's weight, 100..900 (400 regular, 700 bold), from its OS/2 table
	italic: bool,
	refs:   int,
	id:     u64, // never reused, unlike the address: caches key on it
}

@(private) g_font_id: u64

// Loads a TrueType / OpenType font from its bytes; nil if they are not one. `data` is not kept.
font_from_bytes :: proc(data: []u8) -> ^Font {
	family, weight, italic, ok := opentype_info(data)
	if !ok do return nil
	f := new(Font)
	f.family = family
	f.weight = weight
	f.italic = italic
	f.refs = 1
	g_font_id += 1
	f.id = g_font_id
	if !g_backend.font_load(f, data) {
		delete(f.family)
		free(f)
		return nil
	}
	return f
}

// Loads a font file; a relative path names an asset, as for bitmap_from_file.
font_from_file :: proc(path: string) -> ^Font {
	return font_from_bytes(g_backend.asset_read(path, context.temp_allocator))
}

font_free :: proc(f: ^Font) {
	if f == nil do return
	f.refs -= 1
	if f.refs > 0 do return
	g_backend.font_free(f)
	delete(f.family)
	free(f)
}

@(private)
font_retain :: proc(f: ^Font) -> ^Font {
	if f != nil do f.refs += 1
	return f
}

// A download in flight (bitmap_fetch's or http_get's). Heap-allocated, since the worker thread
// has its own context: only `url`, `user_agent`, `timeout_ms`, the request, `status` and `data` are touched
// off the UI thread.
@(private) Fetch :: struct {
	url:        string,
	user_agent: string, // "" the platform's
	timeout_ms: int,    // 0 the platform's
	method:     string, // "" = GET (bitmap_fetch)
	headers:    string, // http_headers_text's lines
	body:       []u8,   // heap; nil for none
	cookies:    bool,   // Http_Request's
	status:     int,    // the HTTP status, 0 without a response
	data:       []u8,   // heap; nil without a response
	on_load:    proc(user: rawptr, b: ^Bitmap),           // bitmap_fetch
	on_done:    proc(user: rawptr, status: int, data: []u8), // http_get
	user:       rawptr,
	max_px:     int, // bitmap_fetch's
	ctx:        runtime.Context,
	site:       runtime.Source_Code_Location, // the app's call, for the log
}

@(private)
fetch_free :: proc(f: ^Fetch) {
	heap := nv_heap()
	delete(f.data, heap)
	delete(f.url, heap)
	delete(f.user_agent, heap)
	delete(f.method, heap)
	delete(f.headers, heap)
	delete(f.body, heap)
	free(f, heap)
}

// The web's bitmap_fetch: the <img> made the bitmap (nil if it failed).
@(private)
fetch_notify_bitmap :: proc(f: ^Fetch, b: ^Bitmap) {
	callback_enter()
	defer callback_exit()
	on_load, user := f.on_load, f.user
	fetch_free(f)
	if on_load != nil do on_load(user, b)
	else do bitmap_free(b)
}

// Backends call this on the UI thread once the download finished (see _fetch_start). An image
// is decoded only from a 2xx answer.
@(private)
fetch_notify :: proc(f: ^Fetch) {
	callback_enter()
	defer callback_exit()
	defer fetch_free(f)
	callback_in_other(f.on_done != nil ? "http_get" : "bitmap_fetch", f.on_done != nil ? "on_done" : "on_load", f.url, f.site)
	if f.on_done != nil {
		f.on_done(f.user, f.status, f.data)
		return
	}
	b := f.status / 100 == 2 ? bitmap_from_bytes(f.data, f.max_px) : nil
	if f.on_load != nil {
		f.on_load(f.user, b)
	} else {
		bitmap_free(b)
	}
}

// How a file dialog ended.
File_Status :: enum { Ok, Cancelled, Failed }

// Asks the user for one file and reads it whole. `on_done` runs later on the main thread, never
// inside file_open; `name` (without a directory) and `data` are valid only during the call. One file
// dialog at a time: a new one cancels the one still open (its on_done gets .Cancelled first). It
// belongs to the top page: if that page pops first, on_done gets .Cancelled before its on_pop. On
// the web, call it from a tap (browsers open the picker only on a user gesture). Not from `build`.
File_Open :: struct {
	title:      string,   // the dialog's message, where the platform shows one
	extensions: []string, // without the dot ("json"); empty for any file
	on_done:    proc(user: rawptr, status: File_Status, name: string, data: []u8),
	user:       rawptr,
	// Optional: a full path the chosen file is copied to (streamed, replacing what is there)
	// instead of being read; `data` is then nil. For files too large to hold. The web has none
	// (.Failed).
	copy_to:    string,
	// Optional, the desktop's only (FILE_OPEN_PATHS): `name` is the chosen file's full path and
	// nothing is read or copied. Elsewhere it is ignored (use copy_to there).
	path_only:  bool,
}

// Whether File_Open.path_only applies here.
FILE_OPEN_PATHS :: (ODIN_OS == .Darwin && !ODIN_PLATFORM_SUBTARGET_IOS) || (ODIN_OS == .Linux && ODIN_PLATFORM_SUBTARGET != .Android) || ODIN_OS == .Windows

// Asks where to save `data` (copied) and writes it there; `name` in on_done is the file's name as
// chosen. On the web it is a download: .Ok at once with `suggested_name`.
File_Save :: struct {
	title:          string,
	suggested_name: string,
	extensions:     []string, // the first is the default
	data:           []u8,
	on_done:        proc(user: rawptr, status: File_Status, name: string), // optional
	user:           rawptr,
	// Optional: a full path whose file is saved (streamed) instead of `data`. For files too large
	// to hold. The web has none (.Failed).
	from_path:      string,
}

// Asks where a file should go before it exists, as a save dialog does (the platform asks before
// replacing one), and writes nothing: `target` is the chosen full path on the desktop, a content
// URI on Android (granted persistently; ACTION_CREATE_DOCUMENT has made it, empty), valid only
// during the call. Write a path yourself; hand a URI to file_publish. iOS and the web have none
// (.Failed). One file dialog at a time, as file_open. Not from `build`.
File_Location :: struct {
	title:          string,
	suggested_name: string,
	extensions:     []string, // the first is the default
	on_done:        proc(user: rawptr, status: File_Status, target: string),
	user:           rawptr,
}

// Copies the file at `from_path` to a target file_choose_location gave. Not tied to a page: it
// may run long after the dialog's page went. `name` in on_done is the target's display name.
// Android streams it on a thread; elsewhere it is a path, copied on the main thread.
File_Publish :: struct {
	target:    string,
	from_path: string,
	on_done:   proc(user: rawptr, status: File_Status, name: string), // optional
	user:      rawptr,
}

// Asks the user for a folder. `on_done` runs later on the main thread, never inside folder_open,
// with the folder's full path (valid only during the call). Where the platform has no folder dialog
// (iOS, Android, the web) it reports .Failed. One file dialog at a time, as file_open. Not from `build`.
Folder_Open :: struct {
	title:   string, // the dialog's message, where the platform shows one
	on_done: proc(user: rawptr, status: File_Status, path: string),
	user:    rawptr,
}

folder_open :: proc(o: Folder_Open, loc := #caller_location) {
	r := file_request_new(false, o.title, "", nil, nil, loc)
	r.folder = true
	r.on_folder, r.user = o.on_done, o.user
	g_backend.file_request(r)
}

file_open :: proc(o: File_Open, loc := #caller_location) {
	r := file_request_new(false, o.title, "", o.extensions, nil, loc)
	r.on_open, r.user = o.on_done, o.user
	r.location = o.path_only && FILE_OPEN_PATHS
	r.path = strings.clone(o.copy_to, nv_heap())
	g_backend.file_request(r)
}

file_choose_location :: proc(l: File_Location, loc := #caller_location) {
	r := file_request_new(true, l.title, l.suggested_name, l.extensions, nil, loc)
	r.location = true
	r.on_save, r.user = l.on_done, l.user
	g_backend.file_request(r)
}

file_publish :: proc(p: File_Publish, loc := #caller_location) {
	r := new(Publish_Request, nv_heap())
	r^ = {target = strings.clone(p.target, nv_heap()), from_path = strings.clone(p.from_path, nv_heap()), on_done = p.on_done, user = p.user, ctx = context, site = app_site(loc)}
	g_backend.file_publish(r)
}

@(private) Publish_Request :: struct {
	target, from_path: string,
	on_done:           proc(user: rawptr, status: File_Status, name: string),
	user:              rawptr,
	ctx:               runtime.Context,
	site:              runtime.Source_Code_Location, // the app's call, for the log
}

// The backends' answer to a file_publish, on the main thread inside a callback bracket; frees it.
@(private)
publish_notify :: proc(r: ^Publish_Request, status: File_Status, name: string) {
	if r.on_done != nil {
		callback_in_other("file_publish", "on_done", "", r.site)
		r.on_done(r.user, status, status == .Ok ? name : "")
	}
	delete(r.target, nv_heap())
	delete(r.from_path, nv_heap())
	free(r, nv_heap())
}

file_save :: proc(s: File_Save, loc := #caller_location) {
	r := file_request_new(true, s.title, s.suggested_name, s.extensions, s.data, loc)
	r.on_save, r.user = s.on_done, s.user
	r.path = strings.clone(s.from_path, nv_heap())
	g_backend.file_request(r)
}

// A file dialog in flight, in nv_heap. The backend reports it exactly once through file_notify,
// however it ends; a detached one (replaced, or its page popped) calls nothing then.
@(private) File_Request :: struct {
	save:       bool,
	folder:     bool,     // folder_open's: `name` is the chosen folder's full path
	location:   bool,     // file_choose_location's (a save that writes nothing) or a path_only open: `name` is the full path
	title:      string,
	name:       string,   // save: the suggestion in; both: the chosen name out (file_set_result)
	extensions: []string,
	data:       []u8,     // save: the bytes to write; open: the bytes read
	path:       string,   // save: File_Save.from_path; open: File_Open.copy_to ("" none)
	on_open:    proc(user: rawptr, status: File_Status, name: string, data: []u8),
	on_save:    proc(user: rawptr, status: File_Status, name: string),
	on_folder:  proc(user: rawptr, status: File_Status, path: string),
	user:       rawptr,
	page:       ^Page_State, // nil once detached
	ctx:        runtime.Context,
	native:     rawptr, // backend: the panel / picker / chooser
	extra:      rawptr, // backend
	site:       runtime.Source_Code_Location, // the app's call, for the log
}

@(private) g_file_request: ^File_Request // the attached one

@(private)
file_request_new :: proc(save: bool, title, name: string, extensions: []string, data: []u8, loc: runtime.Source_Code_Location) -> ^File_Request {
	assert(len(g_nav) > 0 && g_nav_building == 0, "nv.file_open / file_save: after run, not inside build", loc = loc)
	file_detach(g_file_request)
	r := new(File_Request, nv_heap())
	r.save, r.ctx, r.page, r.site = save, context, g_nav[len(g_nav) - 1], app_site(loc)
	r.title = strings.clone(title, nv_heap())
	r.name = strings.clone(name, nv_heap())
	r.extensions = make([]string, len(extensions), nv_heap())
	for e, i in extensions do r.extensions[i] = strings.clone(e, nv_heap())
	r.data = slice.clone(data, nv_heap())
	g_file_request = r
	return r
}

// The chosen file's name (copied; a path keeps only its last part, a folder or location all of it) and, for an
// open, its bytes (taken: allocated with nv_heap).
@(private)
file_set_result :: proc(r: ^File_Request, name: string, data: []u8 = nil) {
	base := name
	if i := strings.last_index_any(base, "/\\"); i >= 0 && !r.folder && !r.location do base = base[i + 1:]
	delete(r.name, nv_heap())
	r.name = strings.clone(base, nv_heap())
	if !r.save {
		delete(r.data, nv_heap())
		r.data = data
	}
}

// A request the platform can't serve: .Failed from the main thread after the call, never inside it.
@(private)
file_fail_later :: proc(r: ^File_Request) {
	post_main_as(proc(data: rawptr) { file_notify((^File_Request)(data), .Failed) }, r, "")
}

// Called by the backends once per request, however it ended; frees it.
@(private)
file_notify :: proc(r: ^File_Request, status: File_Status) {
	if r.page != nil {
		if g_file_request == r do g_file_request = nil
		r.page = nil
		callback_enter()
		defer callback_exit()
		file_report(r, status)
	}
	file_request_free(r)
}

// The app hears .Cancelled now; the backend's answer, when it comes, is dropped.
@(private)
file_detach :: proc(r: ^File_Request) {
	if r == nil || r.page == nil do return
	if g_file_request == r do g_file_request = nil
	r.page = nil
	callback_enter()
	defer callback_exit()
	file_report(r, .Cancelled)
}

@(private)
file_detach_page :: proc(e: ^Page_State) {
	if g_file_request != nil && g_file_request.page == e do file_detach(g_file_request)
}

@(private)
file_report :: proc(r: ^File_Request, status: File_Status) {
	noun := r.folder ? "folder_open" : r.save ? (r.location ? "file_choose_location" : "file_save") : "file_open"
	callback_in_other(noun, "on_done", r.title, r.site)
	if r.folder {
		if r.on_folder != nil do r.on_folder(r.user, status, status == .Ok ? r.name : "")
	} else if r.save {
		if r.on_save != nil do r.on_save(r.user, status, status == .Ok ? r.name : "")
	} else if r.on_open != nil {
		r.on_open(r.user, status, status == .Ok ? r.name : "", status == .Ok ? r.data : nil)
	}
}

@(private)
file_request_free :: proc(r: ^File_Request) {
	delete(r.title, nv_heap())
	delete(r.name, nv_heap())
	for e in r.extensions do delete(e, nv_heap())
	delete(r.extensions, nv_heap())
	delete(r.data, nv_heap())
	delete(r.path, nv_heap())
	free(r, nv_heap())
}

// How an image fills its view (Flutter's BoxFit).
Fit :: enum {
	Contain, // the whole image, letterboxed
	Cover,   // fills the view, cropped
	Fill,    // stretched
}

// An image view. It shows `bitmap` at once, or else downloads `url` and shows it once it is
// loaded. Its natural size is `width` × `height` when given, else the bitmap's (1 px per
// point / dp), and 0 while there is no bitmap; the cross axis of a Row / Column still stretches.
Image :: struct {
	bitmap: ^Bitmap, // the widget takes its own reference
	url:    string,
	fit:    Fit,
	width:  f64,     // points / dp; 0 for the bitmap's
	height: f64,
}

Image_Handle :: Handle(Image_State)

@(private) Image_State :: struct {
	slot: Slot_Id,
	image:  Image,   // image.bitmap and image.url are not used past image_create (see bitmap)
	ctx:    runtime.Context,
	root:   View,    // view embedded by the app
	view:   rawptr,  // NVImageView* / ImageView / GtkPicture* (GTK 3: GtkDrawingArea*) / NVImage HWND; the handle holds a reference
	bitmap: ^Bitmap, // the one shown; owned reference
	seq:    int,     // bumped by every image_set_bitmap, so a fetch that lost the race is dropped
	fetch:  ^Image_Fetch, // the download of `url` in flight; the handle's death detaches it
}

image_create :: proc(i: Image, loc := #caller_location) -> Image_Handle {
	h := handle_new(Image_State, loc)
	h.image = i
	h.image.bitmap, h.image.url = nil, ""
	h.ctx = context
	h.bitmap = bitmap_retain(i.bitmap)
	scope_on_dispose(image_dispose, h)
	g_backend.image_init(h)
	node_new(h.root, Node_Leaf{measure = proc(n: ^Node) -> [2]f64 { return image_natural_size((^Image_State)(n.kind.(Node_Leaf).user)) }, user = h, stale = true})
	if i.bitmap == nil && i.url != "" {
		// On the heap: the download can land after the page and its scope are gone.
		t := new(Image_Fetch, nv_heap())
		t^ = {h, h.seq}
		h.fetch = t
		bitmap_fetch(i.url, image_fetched, t, loc = loc)
	}
	return handle_of(h)
}

@(private)
image_dispose :: proc(data: rawptr) {
	h := (^Image_State)(data)
	if h.fetch != nil do h.fetch.h = nil // the download lands on nothing
	bitmap_free(h.bitmap)
}

@(private)
image_view :: proc(handle: Image_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Shows `b` (nil for nothing) instead of the current bitmap, or of the one still downloading.
image_set_bitmap :: proc(handle: Image_Handle, b: ^Bitmap, loc := #caller_location) {
	h, ok := handle_get(handle, "image_set_bitmap", loc)
	if !ok do return
	h.seq += 1
	old := h.bitmap
	h.bitmap = bitmap_retain(b)
	node_remeasure(h.root)
	g_backend.image_set_bitmap(h)
	bitmap_free(old)
}

@(private) Image_Fetch :: struct {
	h:   ^Image_State, // nil once the handle's scope died
	seq: int,
}

@(private)
image_fetched :: proc(user: rawptr, b: ^Bitmap) {
	t := (^Image_Fetch)(user)
	defer free(t, nv_heap())
	if t.h != nil {
		t.h.fetch = nil
		if t.h.seq == t.seq && b != nil do image_set_bitmap(handle_of(t.h), b)
	}
	bitmap_free(b)
}

// Natural size in points / dp.
@(private)
image_natural_size :: proc "contextless" (h: ^Image_State) -> [2]f64 {
	s := [2]f64{h.image.width, h.image.height}
	if h.bitmap == nil do return s
	sw, sh := bitmap_size(h.bitmap)
	bw, bh := f64(sw), f64(sh)
	switch {
	case s.x <= 0 && s.y <= 0: s = {bw, bh}
	case s.x <= 0:             s.x = s.y * bw / bh // one side given: keep the aspect ratio
	case s.y <= 0:             s.y = s.x * bh / bw
	}
	return s
}

// Where the bitmap goes in a w × h view, for the backends that draw it themselves.
@(private)
image_fit_rect :: proc "contextless" (fit: Fit, b: ^Bitmap, w, h: f64) -> [4]f64 {
	sw, sh := bitmap_size(b)
	bw, bh := f64(sw), f64(sh)
	if fit == .Fill || bw <= 0 || bh <= 0 do return {0, 0, w, h}
	s := fit == .Contain ? min(w / bw, h / bh) : max(w / bw, h / bh)
	return {(w - bw * s) / 2, (h - bh * s) / 2, bw * s, bh * s}
}

// Flutter's CircularProgressIndicator: a Material arc, drawn by the core on a canvas inside a
// fixed-size Container rather than a platform spinner (only AppKit has a determinate one, Win32
// none). Indeterminate, it animates by asking for the next frame from inside its own on_draw (the
// Bench's loop), so it costs nothing while its page is hidden or popped. A Row / Column stretches
// the cross axis; the circle stays `size` and centered. Default colors follow a light / dark flip.
Progress :: struct {
	value:       Maybe(f64), // nil = indeterminate; else 0..1 (clamped)
	color:       Color,      // alpha 0 = the palette's accent
	track_color: Color,      // the full circle under the arc; alpha 0 = none
	stroke:      f64,        // points / dp; 4 when 0
	size:        f64,        // the diameter including the stroke; 36 when 0. Linear: the width, 0 = as wide as its parent lays it out
	linear:      bool,       // Flutter's LinearProgressIndicator: a bar `stroke` high (4 when 0)
}

Progress_Handle :: Handle(Progress_State)

@(private) Progress_State :: struct {
	slot: Slot_Id,
	progress:   Progress,
	root:       View, // the container's root; embedded by the app
	container:  ^Container_State,
	canvas:     ^Canvas_State,
	start:      time.Tick, // origin of the indeterminate motion
	prev, next: ^Progress_State, // g_progress
}

// Every live progress, so theme_notify can repaint them (their default color is the palette's).
// Linked through the handles, which live in their scopes' arenas; progress_dispose unlinks.
@(private) g_progress: ^Progress_State

progress_create :: proc(p: Progress, loc := #caller_location) -> Progress_Handle {
	h := handle_new(Progress_State, loc)
	h.progress = p
	if h.progress.stroke <= 0 do h.progress.stroke = 4
	if h.progress.size <= 0 && !p.linear do h.progress.size = 36
	h.start = clock_tick()
	h.canvas = state(canvas_create({on_draw = p.linear ? progress_draw_linear : progress_draw, user = h}, loc))
	size := h.progress.size
	h.container = state(container_create({child = h.canvas.root, width = size, height = p.linear ? h.progress.stroke : size}))
	h.root = h.container.root
	h.next = g_progress
	if g_progress != nil do g_progress.prev = h
	g_progress = h
	scope_on_dispose(progress_dispose, h)
	return handle_of(h)
}

@(private)
progress_dispose :: proc(data: rawptr) {
	h := (^Progress_State)(data)
	if h.prev != nil do h.prev.next = h.next
	else do g_progress = h.next
	if h.next != nil do h.next.prev = h.prev
}

@(private)
progress_view :: proc(handle: Progress_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// nil switches to indeterminate (the motion continues where it was), a number to determinate.
progress_set_value :: proc(handle: Progress_Handle, value: Maybe(f64), loc := #caller_location) {
	h, ok := handle_get(handle, "progress_set_value", loc)
	if !ok do return
	h.progress.value = value
	canvas_redraw(handle_of(h.canvas))
}

@(private)
progress_draw :: proc(user: rawptr, p: ^Painter, w, h: f64) {
	ph := (^Progress_State)(user)
	pr := ph.progress
	r := (min(w, h, pr.size) - pr.stroke) / 2
	if r <= 0 do return
	cx, cy := w / 2, h / 2
	if pr.track_color.a > 0 do stroke_arc(p, cx, cy, r, 0, 360, pr.track_color, pr.stroke)
	color := pr.color.a > 0 ? pr.color : theme_palette().accent
	start, sweep: f64
	if v, ok := pr.value.?; ok {
		start, sweep = -90, clamp(v, 0, 1) * 360
	} else {
		start, sweep = progress_arc(time.duration_milliseconds(time.tick_diff(ph.start, clock_tick())))
		canvas_redraw(handle_of(ph.canvas)) // the next frame
	}
	if sweep > 0 do stroke_arc(p, cx, cy, r, start, sweep, color, pr.stroke)
}

@(private)
progress_draw_linear :: proc(user: rawptr, p: ^Painter, w, h: f64) {
	ph := (^Progress_State)(user)
	pr := ph.progress
	color := pr.color.a > 0 ? pr.color : theme_palette().accent
	track := pr.track_color
	if track.a == 0 do track = {color.r, color.g, color.b, color.a * 0.24} // Material 3's track: the colour, faint
	fill_rect(p, 0, 0, w, h, track)
	if v, ok := pr.value.?; ok {
		if v > 0 do fill_rect(p, 0, 0, w * clamp(v, 0, 1), h, color)
		return
	}
	a, b := progress_linear_segments(time.duration_milliseconds(time.tick_diff(ph.start, clock_tick())))
	for seg in ([2][2]f64{a, b}) {
		x0, x1 := clamp(seg[0], 0, 1) * w, clamp(seg[1], 0, 1) * w
		if x1 > x0 do fill_rect(p, x0, 0, x1 - x0, h, color)
	}
	canvas_redraw(handle_of(ph.canvas))
}

// Flutter's indeterminate LinearProgressIndicator at `ms`: two segments sweep right within each
// 1800 ms cycle (fractions of the width, start and end; may run past 0..1).
@(private)
progress_linear_segments :: proc "contextless" (ms: f64) -> (a, b: [2]f64) {
	t := ms / 1800
	t -= f64(i64(t))
	ease :: proc "contextless" (t, from, to: f64) -> f64 { return fast_out_slow_in(clamp((t - from) / (to - from), 0, 1)) }
	// Flutter's line 1: head 0..750 ms, tail 333..1083 ms; line 2: head 1000..1567, tail 1267..1800.
	a = {-0.2 + ease(t, 333.0 / 1800, 1083.0 / 1800) * 1.5, -0.2 + ease(t, 0, 750.0 / 1800) * 1.5}
	b = {-0.2 + ease(t, 1267.0 / 1800, 1.0) * 1.5, -0.2 + ease(t, 1000.0 / 1800, 1567.0 / 1800) * 1.5}
	return
}

// Flutter's indeterminate motion (_CircularProgressIndicatorPainter) at `ms`, in degrees: within
// each 1333 ms cycle the head runs ahead over the first half and the tail catches up over the
// second, both on the fast-out-slow-in curve, while the whole arc turns once per 2222 ms and
// creeps 90° per cycle.
@(private)
progress_arc :: proc "contextless" (ms: f64) -> (start, sweep: f64) {
	cycle := ms / 1333
	cycle -= f64(i64(cycle))
	turn := ms / 2222
	turn -= f64(i64(turn))
	head := fast_out_slow_in(clamp(cycle * 2, 0, 1))
	tail := fast_out_slow_in(clamp(cycle * 2 - 1, 0, 1))
	start = -90 + tail * 270 + turn * 360 + cycle * 90
	sweep = max((head - tail) * 270, 0.06)
	return
}

// Material's standard curve, cubic-bezier(0.4, 0, 0.2, 1): solve x(s) = t by bisection (x is
// monotonic), then return y(s).
@(private)
fast_out_slow_in :: proc "contextless" (t: f64) -> f64 {
	bezier :: proc "contextless" (a, b, s: f64) -> f64 {
		u := 1 - s
		return 3 * u * u * s * a + 3 * u * s * s * b + s * s * s
	}
	lo, hi := 0.0, 1.0
	for _ in 0..<30 {
		mid := (lo + hi) / 2
		if bezier(0.4, 0.2, mid) < t do lo = mid
		else do hi = mid
	}
	return bezier(0, 1, (lo + hi) / 2)
}

// A card over the current page, inside the window (not a separate OS window). A modal dialog dims
// the page and blocks it; a non-modal one floats over a page that stays usable. `content` is any
// view the app built from the widgets; it keeps its natural size (a bare list or canvas has none).
// `content` belongs to the page (its widgets live until the page pops); `build` instead makes the
// content when the dialog shows, in the dialog's own scope, so its widgets go when it closes.
// The buttons sit in a row under the content and never close the dialog on their own: a callback
// gets the handle and calls `dialog_close` when it wants to; a `dismissible` modal one also closes
// on a tap on the scrim. The dialog belongs to the page on top when it is shown: it hides under a
// page pushed later and closes when its page pops.
Dialog :: struct {
	title:    string,              // copied; "" for none
	content:  View,                // optional
	buttons:  []Dialog_Button,     // copied
	modal:    bool,
	on_close: proc(user: rawptr),  // optional; after the dialog is gone (the last call the handle is valid for)
	user:     rawptr,
	build:    proc(user: rawptr, h: Dialog_Handle) -> View, // optional; replaces `content`
	width:    f64,                 // the card's width in points / dp; 0 = 320; at most the window's less 32
	radius:   f64,                 // the card's corner radius; 0 = the platform's
	light:    bool,                // a white card in the light appearance (its controls too), whatever the theme
	scrim:    Color,               // modal: the dimming layer; alpha 0 = black at 40%
	dismissible: bool,             // modal: a tap on the scrim closes it (dialog_close; Flutter's barrierDismissible)
	padding:  Maybe(Insets),       // around the title, content and buttons; nil = 16 on every side; negative counts as 0
}

@(private) DIALOG_WIDTH :: 320.0
@(private) DIALOG_SCRIM :: Color{0, 0, 0, 0.4}
@(private) DIALOG_LIGHT :: Color{1, 1, 1, 1} // the light card
@(private) DIALOG_LIGHT_TEXT :: Color{0, 0, 0, 1}
@(private) DIALOG_PADDING :: 16.0
@(private) DIALOG_EDGE    :: 16.0 // the card's least distance from the window's sides

// The card's width before the window clamps it.
@(private)
dialog_width :: proc "contextless" (h: ^Dialog_State) -> f64 {
	return h.dialog.width > 0 ? h.dialog.width : DIALOG_WIDTH
}

@(private)
dialog_radius :: proc "contextless" (h: ^Dialog_State, platform: f64) -> f64 {
	return h.dialog.radius > 0 ? h.dialog.radius : platform
}

@(private)
dialog_scrim :: proc "contextless" (h: ^Dialog_State) -> Color {
	return h.dialog.scrim.a > 0 ? h.dialog.scrim : DIALOG_SCRIM
}

Dialog_Button :: struct {
	title:    string, // copied
	on_click: proc(user: rawptr, dialog: Dialog_Handle), // optional
	user:     rawptr,
	kind:     Button_Kind, // as Button's: .Text for Material's dialog actions
	color:    Color,       // as Button's (a destructive red)
}

Dialog_Handle :: Handle(Dialog_State)

@(private) Dialog_State :: struct {
	slot: Slot_Id,
	dialog:  Dialog,               // dialog.title is an owned copy; dialog.buttons is not kept (see buttons)
	ctx:     runtime.Context,
	page:    ^Page_State,         // the page it was shown on
	body:    View,                 // Container (Dialog.padding) of a Column [title label, content, Row of buttons]; owned by the card
	title:   ^Label_State,        // nil without a title
	buttons: []^Dialog_Button_Handle,
	card:    rawptr,               // NSBox* / UIView* / FrameLayout global ref / GtkBox* / NVDialog HWND
	scrim:   rawptr,               // the dimming layer, modal only
	hidden:  bool,                 // another page is on top of its page
	scope:   ^Scope,               // the body's widgets; handed to the backend by _dialog_close
}

@(private) Dialog_Button_Handle :: struct {
	dialog: ^Dialog_State,
	button: Dialog_Button, // button.title is an owned copy
	handle: ^Button_State,
}

// Shown dialogs in show order, and dialogs shown from inside a `build`, which appear once the
// page is shown (nav_present).
@(private) g_dialogs:         [dynamic]^Dialog_State
@(private) g_dialogs_pending: [dynamic]^Dialog_State

// Shows a dialog over the top page. From inside a `build`, it appears once that page is shown.
dialog_show :: proc(d: Dialog, loc := #caller_location) -> Dialog_Handle {
	assert(len(g_nav) > 0, "nv.dialog_show before nv.run", loc = loc)
	tip_hide_all()
	h := new(Dialog_State)
	h.dialog = d
	h.slot = handle_make(h, Dialog_State, loc)
	h.dialog.title = strings.clone(d.title)
	h.dialog.buttons = nil // the app's slice; not kept
	h.ctx = context
	h.page = g_nav[len(g_nav) - 1] // inside a build: the page being built, already on the stack
	h.buttons = make([]^Dialog_Button_Handle, len(d.buttons))
	for b, i in d.buttons {
		bh := new(Dialog_Button_Handle)
		bh.dialog = h
		bh.button = b
		bh.button.title = strings.clone(b.title)
		h.buttons[i] = bh
	}
	if g_nav_building > 0 {
		append(&g_dialogs_pending, h)
		return handle_of(h)
	}
	dialog_present(h)
	return handle_of(h)
}

// Removes the dialog, calls `on_close` and frees the handle. The title and the buttons live in the
// dialog's own scope, which the backend retires once the card is gone.
dialog_close :: proc(handle: Dialog_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "dialog_close", loc)
	if !ok do return
	if i, found := slice.linear_search(g_dialogs_pending[:], h); found {
		ordered_remove(&g_dialogs_pending, i) // never shown: nothing to take down
	} else {
		j, shown := slice.linear_search(g_dialogs[:], h)
		if !shown do return
		ordered_remove(&g_dialogs, j) // before _dialog_close: the backend reads dialog_top_modal for the state after
		menu_close_scope(h.scope)
		if h.scope != nil do h.scope.detached = true // its buttons call the app no more (on_close frees)
		g_backend.dialog_close(h) // retires h.scope now or later
		h.card, h.scrim, h.body, h.scope = nil, nil, nil, nil
	}
	if h.dialog.on_close != nil {
		callback_enter()
		defer callback_exit()
		callback_in(h.slot, "on_close")
		h.dialog.on_close(h.dialog.user)
	}
	dialog_free(h)
}

// Builds the body from the framework's own widgets, so the backends only add the card and the
// scrim: a Column of the title (a bold label), the content and a Row of the buttons (equal widths).
// These belong to the dialog's scope, as does what `build` makes; the app's `content` stays in the
// page's.
@(private)
dialog_present :: proc(h: ^Dialog_State) {
	h.scope = scope_new()
	outer := g_scope_override
	g_scope_override = h.scope
	defer g_scope_override = outer
	content := h.dialog.content
	if h.dialog.build != nil {
		callback_in(h.slot, "build")
		content = h.dialog.build(h.dialog.user, handle_of(h))
	}
	children := make([dynamic]Flex_Child, context.temp_allocator)
	if h.dialog.title != "" {
		style: Text_Style
		if h.dialog.light do style.color = DIALOG_LIGHT_TEXT
		h.title = state(label_create({text = h.dialog.title, heading = true, style = style}))
		append(&children, Flex_Child{h.title.root, 0})
	}
	if content != nil do append(&children, Flex_Child{content, 0})
	if len(h.buttons) > 0 {
		row := make([]Flex_Child, len(h.buttons), context.temp_allocator)
		for bh, i in h.buttons {
			b := bh.button
			bh.handle = state(button_create({title = b.title, on_click = dialog_button_clicked, user = bh, kind = b.kind, color = b.color}, g_slots[h.slot.index].site))
			row[i] = {bh.handle.root, 1}
		}
		append(&children, Flex_Child{state(row_create(row, spacing = 8)).root, 0})
	}
	column := state(column_create(children[:], spacing = 12)).root
	pad := insets_clamped(h.dialog.padding.? or_else insets_all(DIALOG_PADDING), "Dialog.padding")
	h.body = state(container_create({child = column, padding = pad})).root
	append(&g_dialogs, h)
	g_backend.dialog_show(h)
}

// The body buttons' on_click. The app's callback may close the dialog, which frees `bh`.
@(private)
dialog_button_clicked :: proc(user: rawptr) {
	bh := (^Dialog_Button_Handle)(user)
	if bh.button.on_click != nil do bh.button.on_click(bh.button.user, handle_of(bh.dialog))
}

@(private)
dialog_free :: proc(h: ^Dialog_State) {
	for bh in h.buttons {
		delete(bh.button.title)
		free(bh)
	}
	delete(h.buttons)
	delete(h.dialog.title)
	slot_release(h.slot.index)
	free(h)
}

// Called by the backends when a modal dialog's scrim (`h.scrim`) was tapped: a dismissible dialog
// closes. It finds the dialog by its scrim, so a late tap on a closed one does nothing.
@(private)
dialog_scrim_notify :: proc "contextless" (scrim: rawptr) {
	if scrim == nil do return
	for d in g_dialogs {
		if d.scrim != scrim do continue
		if !d.dialog.dismissible || d.hidden do return
		context = d.ctx
		callback_enter()
		defer callback_exit()
		dialog_close(handle_of(d))
		return
	}
}

// The visible modal dialog of the top page, or nil. Contextless for the Win32 layout code.
@(private)
dialog_top_modal :: proc "contextless" () -> ^Dialog_State {
	if len(g_nav) == 0 do return nil
	return dialog_page_modal(g_nav[len(g_nav) - 1])
}

@(private)
dialog_page_modal :: proc "contextless" (page: ^Page_State) -> ^Dialog_State {
	#reverse for d in g_dialogs {
		if d.page == page && d.dialog.modal && !d.hidden do return d
	}
	return nil
}

@(private)
dialog_close_page :: proc(page: ^Page_State) {
	menu_close_page(page)
	for i := len(g_dialogs) - 1; i >= 0; i -= 1 {
		if i < len(g_dialogs) && g_dialogs[i].page == page do dialog_close(handle_of(g_dialogs[i])) // on_close may close others
	}
	for i := len(g_dialogs_pending) - 1; i >= 0; i -= 1 {
		if i < len(g_dialogs_pending) && g_dialogs_pending[i].page == page do dialog_close(handle_of(g_dialogs_pending[i]))
	}
}

@(private)
dialog_set_page_hidden :: proc(page: ^Page_State, hidden: bool) {
	for d in g_dialogs {
		if d.page != page || d.hidden == hidden do continue
		d.hidden = hidden
		g_backend.dialog_set_hidden(d, hidden)
	}
}

@(private)
dialog_flush_pending :: proc() {
	for len(g_dialogs_pending) > 0 {
		h := g_dialogs_pending[0]
		ordered_remove(&g_dialogs_pending, 0)
		dialog_present(h)
	}
}

// Light or dark appearance; System follows the OS setting, live.
Mode :: enum { System, Light, Dark }

// Default is the widget's own weight (bold for headings and list titles, regular otherwise).
Weight :: enum { Default, Regular, Medium, Semibold, Bold }

// A font (the system family, or a loaded `Font`) and a text color. Zero fields inherit: a widget's
// style falls back to the theme's style for its role, and whatever is still zero is the platform's
// default (its font size for that widget, the weight above, the adaptive label color). A loaded
// font is one face: a `weight` or `italic` over it is best effort (Android derives a Typeface,
// Linux and Windows pick among the family's installed faces or synthesize, Apple keeps the face).
// `letter_spacing` and `line_height` apply to labels and canvas text only; the other widgets ignore them.
Text_Style :: struct {
	size:           f64, // points / dp (sp on Android)
	weight:         Weight,
	italic:         bool,
	color:          Color, // alpha 0 = the platform's text color, which follows light / dark
	font:           ^Font, // nil = the system font; the widget keeps its own reference
	letter_spacing: f64,   // points after every character, the last too (Flutter's letterSpacing); negative tightens
	line_height:    f64,   // a multiple of the size (Flutter's height): lines that far apart, the line box that high; 0 = the font's own
}

// The app-wide look, set once before `run`. The mode can change later (`theme_set_mode`), and
// with System it follows the OS; `on_change` runs whenever the resolved light / dark flips, so
// the app can redraw its canvases with the new palette. The text styles and the accent apply to
// widgets created afterwards.
Theme :: struct {
	mode:      Mode,
	accent:    Color,      // alpha 0 = the platform's accent: buttons, the caret, list selection, the bar
	body:      Text_Style, // labels, inputs, buttons and canvas text
	heading:   Text_Style, // heading labels and dialog titles
	bar_title: Text_Style, // the page title in the bar on iOS, Android and Windows (centred); zero: `heading`
	on_change: proc(user: rawptr), // optional
	user:      rawptr,
}

// The theme's colors for custom drawing, for the current light / dark.
Palette :: struct {
	background:     Color, // the page
	surface:        Color, // cards, canvases
	text:           Color,
	secondary_text: Color,
	separator:      Color,
	accent:         Color,
}

PALETTE_LIGHT :: Palette{
	background     = {1, 1, 1, 1},
	surface        = {0.96, 0.96, 0.98, 1},
	text           = {0.1, 0.1, 0.12, 1},
	secondary_text = {0.45, 0.45, 0.5, 1},
	separator      = {0.8, 0.8, 0.83, 1},
	accent         = {0, 0.48, 1, 1},
}

PALETTE_DARK :: Palette{
	background     = {0.11, 0.11, 0.12, 1},
	surface        = {0.17, 0.17, 0.19, 1},
	text           = {0.95, 0.95, 0.97, 1},
	secondary_text = {0.6, 0.6, 0.65, 1},
	separator      = {0.3, 0.3, 0.33, 1},
	accent         = {0.04, 0.52, 1, 1},
}

// Backends implement _theme_system_dark (the OS setting), _theme_system_accent (alpha 0 if the
// platform has none), _theme_apply_mode (make the native UI force or follow g_theme.mode) and
// _theme_recolor (repaint what the platform doesn't adapt by itself after g_dark changed). Each
// calls theme_start once the platform is up and before the root page is built, and theme_notify
// when the OS appearance changed.
@(private) g_theme:      Theme
@(private) g_dark:       bool // resolved
@(private) g_theme_live: bool // theme_start ran

theme_set :: proc(t: Theme, loc := #caller_location) {
	assert(len(g_nav) == 0, "nv.theme_set after nv.run", loc = loc)
	g_theme = t
}

theme_set_mode :: proc(m: Mode) {
	g_theme.mode = m
	if !g_theme_live do return
	g_backend.theme_apply_mode()
	theme_notify()
}

theme_mode :: proc() -> Mode {
	return g_theme.mode
}

// The bar's title style: the theme's `bar_title`, else its `heading`.
@(private)
theme_bar_title :: proc "contextless" () -> Text_Style {
	return text_style_unspaced(g_theme.bar_title != {} ? g_theme.bar_title : g_theme.heading)
}

// The resolved appearance: true for dark.
theme_dark :: proc() -> bool {
	return g_theme_live ? g_dark : theme_resolve_dark()
}

theme_palette :: proc() -> Palette {
	p := theme_dark() ? PALETTE_DARK : PALETTE_LIGHT
	if g_theme.accent.a > 0 {
		p.accent = g_theme.accent
	} else if a := g_backend.theme_system_accent(); a.a > 0 {
		p.accent = a
	}
	return p
}

@(private)
theme_resolve_dark :: proc() -> bool {
	switch g_theme.mode {
	case .Light: return false
	case .Dark:  return true
	case .System: return g_backend.theme_system_dark()
	}
	return false
}

@(private)
theme_start :: proc() {
	g_backend.theme_apply_mode()
	g_dark = theme_resolve_dark()
	g_theme_live = true
}

// The OS appearance or the mode changed: recolors and tells the app if light / dark flipped.
@(private)
theme_notify :: proc() {
	if !g_theme_live do return
	dark := theme_resolve_dark()
	if dark == g_dark do return
	g_dark = dark
	g_backend.theme_recolor()
	for p := g_progress; p != nil; p = p.next do canvas_redraw(handle_of(p.canvas))
	for l := g_canvas_lists; l != nil; l = l.next do canvas_redraw(handle_of(l.canvas)) // default colours follow the palette
	scaffold_recolor()
	if g_theme.on_change != nil {
		callback_enter()
		defer callback_exit()
		callback_in_other("theme", "on_change")
		g_theme.on_change(g_theme.user)
	}
}

// `s` over `base`, field by field.
@(private)
text_style_merge :: proc "contextless" (s, base: Text_Style) -> Text_Style {
	out := s
	if out.size <= 0 do out.size = base.size
	if out.weight == .Default do out.weight = base.weight
	out.italic ||= base.italic
	if out.color.a == 0 do out.color = base.color
	if out.font == nil do out.font = base.font
	if out.letter_spacing == 0 do out.letter_spacing = base.letter_spacing
	if out.line_height <= 0 do out.line_height = base.line_height
	return out
}

// `s` without what only labels and canvas text take.
@(private)
text_style_unspaced :: proc "contextless" (s: Text_Style) -> Text_Style {
	out := s
	out.letter_spacing, out.line_height = 0, 0
	return out
}

// One line's box for a font's natural ascent and descent: with a line height, `line_height × size`
// high, the ascent scaled in proportion (Flutter's default leading); `baseline` is from its top.
@(private)
text_line_box :: proc "contextless" (ascent, descent: f64, s: Text_Style) -> (baseline, height: f64) {
	natural := ascent + descent
	if s.line_height <= 0 || natural <= 0 do return ascent, natural
	height = s.line_height * s.size
	return ascent * height / natural, height
}

// The weight to use, `bold` being the widget's default.
@(private)
text_weight :: proc "contextless" (w: Weight, bold: bool) -> Weight {
	if w != .Default do return w
	return bold ? .Bold : .Regular
}

// Opt-in automation for a test harness (an app's E2E control socket): what is on screen, with
// window rects, and taps, drags and typing through the widgets' own callbacks, as a user's would
// arrive. Off until `automation_enable`; while off every hook is one bool test.
//
// What is listed: the text the app draws on its canvases (draw_text, draw_text_rotated) and the
// areas it names on them (auto_region), labels, buttons and inputs, views it tagged
// (view_set_auto) and the bar's buttons (back, menu, actions). A canvas's list is the one its last
// draw recorded, which is what it shows: it draws again whenever that changes. Rects are in window
// points with the origin top-left: the whole window (title bar included) on macOS, the client
// area on Windows, the same picture automation_png renders. Backends: macOS and Windows
// (automation_macos.odin, automation_windows.odin; internals in automation.odin); elsewhere
// nothing is listed.

Auto_Kind :: enum u8 {
	Text,       // a canvas's draw_text
	Region,     // auto_region: an area of a canvas with a type, key or tooltip
	Control,    // auto_region: a tappable area without text of its own (an icon button)
	Scrollable, // auto_region: a scrolling area, with how much is out of view
	Barrier,    // auto_region: what its canvas drew under it before can't be hit (a sheet, a menu)
	Label,
	Button,
	Field,      // an Input
	View,       // a view tagged with view_set_auto
	Chrome,     // a bar button: back, menu, an action
}

// A switch's or checkbox's state, for the areas that have one.
Auto_Value :: enum u8 { None, Off, On }

Auto_Scroll :: struct {
	vertical:      bool,
	before, after: f64, // points out of view before / after the shown part
}

Auto_Element :: struct {
	kind:        Auto_Kind,
	type:        string, // the strings belong to the snapshot's allocator
	key:         string,
	tooltip:     string,
	text:        string, // drawn text, a label's text, a button's title, a field's value
	placeholder: string,
	value:       Auto_Value,
	scroll:      Auto_Scroll,
	rect:        [4]f64, // x, y, width, height in window points, cut to what is shown
	hit:         bool,   // a tap at the rect's centre reaches it; a label: nothing covers it there
	disabled:    bool,   // a button greyed out by button_set_enabled: a tap does nothing
	view:        View,   // the native view it is in
	canvas:      rawptr, // its canvas (^Canvas_State) for canvas elements, else nil
	seq:         int,    // draw order on its canvas
}

// Starts recording. Call it before `run`.
automation_enable :: proc() {
	g_auto.on = true
}

automation_enabled :: proc "contextless" () -> bool {
	return g_auto.on
}

// Names an area of the canvas being drawn, in the canvas's coordinates (the current transform
// and clip apply): `.Region` gives it a type, key or tooltip (a card, a page drawn on the canvas),
// `.Control` makes an icon or a tappable area without text findable, `.Scrollable` reports a
// scrolling area, `.Barrier` hides what was drawn under it before from hit tests. Only inside
// on_draw. Without automation_enable only the tooltip and cursor areas are kept: a `tooltip` shows on hover (the
// desktops' native tooltip) or after a long press (a bubble), as Flutter's Tooltip, for the topmost
// such area at the pointer that no later `.Barrier` covers. A `cursor` likewise sets the mouse
// cursor over the area (Flutter's MouseRegion), the topmost such area's (cursor.odin).
// A `link` is the URL a tap on the area opens (a row's article); the web's semantics mirror
// (nv.start's `semantics`) shows it as a link, elsewhere it is only recorded.
auto_region :: proc(p: ^Painter, kind: Auto_Kind, x, y, w, h: f64, type := "", key := "", tooltip := "", text := "", value := Auto_Value.None, scroll := Auto_Scroll{}, cursor := Cursor.Default, link := "", loc := #caller_location) {
	if tooltip != "" || cursor != .Default || kind == .Barrier do tip_record(p, {x, y, w, h}, tooltip, cursor, kind == .Barrier)
	if !g_auto.on do return
	assert(kind == .Region || kind == .Control || kind == .Scrollable || kind == .Barrier, "auto_region: a region kind", loc = loc)
	auto_record(p, kind, {x, y, w, h}, type, key, tooltip, text, value, scroll, link = link)
}

// Tags a view for automation_snapshot, as a type (a page's body: "LivePage"), a key or a tooltip.
// Call it while the page the view belongs to is the one being built (or the top page): the tag
// goes with that page's widgets. A `tooltip` is also the view's native tooltip, automation or not
// (hover on the desktops, a long press on Android and iOS). Called again for the same view, it
// replaces the tag's type and key, and its tooltip when one is given (a native one stays).
view_set_auto :: proc(handle: Handle($T), type: string, key := "", tooltip := "", loc := #caller_location) {
	v := view_of(handle, "view_set_auto", loc)
	if v == nil do return
	if tooltip != "" do g_backend.view_set_tooltip(v, tooltip)
	if !g_auto.on do return
	#reverse for t in g_auto.tags do if t.view == v {
		auto_tag_set(&t.type, type)
		auto_tag_set(&t.key, key)
		if tooltip != "" do auto_tag_set(&t.tooltip, tooltip)
		return
	}
	t := scope_new_in(Auto_Tag)
	t^ = {view = v}
	auto_tag_set(&t.type, type)
	auto_tag_set(&t.key, key)
	auto_tag_set(&t.tooltip, tooltip)
	append_auto(&g_auto.tags, t)
	scope_on_dispose(auto_tag_dispose, t)
}

// What is on screen now: the bar's buttons, then the widgets in creation order, a canvas followed
// by what it drew in draw order. Only on the main thread; the elements are valid until the next
// callback returns (a handle may go with its page).
automation_snapshot :: proc(allocator := context.allocator) -> []Auto_Element {
	out := make([dynamic]Auto_Element, allocator)
	if !g_auto.on do return out[:]
	win := g_auto_backend.window()
	g_auto_backend.chrome(&out, allocator)
	for t in g_auto.tags {
		r, _, shown := auto_shown(t.view, win)
		if !shown do continue
		append(&out, Auto_Element{kind = .View, type = strings.clone(t.type, allocator), key = strings.clone(t.key, allocator), tooltip = strings.clone(t.tooltip, allocator), rect = r, view = t.view})
	}
	for w in g_auto.widgets {
		r, o, shown := auto_shown(w.root, win)
		if !shown do continue
		switch w.kind {
		case .Label:
			h := (^Label_State)(w.ptr)
			append(&out, Auto_Element{kind = .Label, text = label_full_text(h, allocator), rect = r, view = w.root})
		case .Button:
			h := (^Button_State)(w.ptr)
			if !scope_live(h.scope) do continue
			append(&out, Auto_Element{kind = .Button, type = button_auto_type(h.button.kind), text = strings.clone(h.button.title, allocator), rect = r, view = w.root, disabled = h.disabled})
		case .Input:
			h := (^Input_State)(w.ptr)
			if !scope_live(h.scope) do continue
			text := h.input.secure ? strings.clone("<hidden>", allocator) : input_text(handle_of(h), allocator)
			append(&out, Auto_Element{kind = .Field, type = "TextField", text = text, placeholder = strings.clone(h.input.placeholder, allocator), rect = r, view = w.root})
		case .Toggle:
			h := (^Toggle_State)(w.ptr)
			if !scope_live(h.scope) do continue
			append(&out, Auto_Element{kind = .Control, type = TOGGLE_AUTO_TYPE[h.toggle.kind], text = strings.clone(h.toggle.label, allocator),
				value = h.toggle.on ? .On : .Off, rect = r, view = w.root, disabled = h.disabled})
		case .Select:
			h := (^Select_State)(w.ptr)
			if !scope_live(h.scope) do continue
			i := h.select.selected
			append(&out, Auto_Element{kind = .Control, type = "DropdownButton", text = strings.clone(i >= 0 ? h.select.options[i] : "", allocator), rect = r, view = w.root, disabled = h.disabled})
		case .Slider:
			h := (^Slider_State)(w.ptr)
			if !scope_live(h.scope) do continue
			append(&out, Auto_Element{kind = .Control, type = "Slider", text = fmt.aprint(h.slider.value, allocator = allocator), rect = r, view = w.root, disabled = h.disabled})
		case .Segmented:
			h := (^Segmented_State)(w.ptr)
			if !scope_live(h.scope) do continue
			i := h.segmented.selected
			append(&out, Auto_Element{kind = .Control, type = "SegmentedButton", text = strings.clone(i >= 0 ? h.segmented.options[i] : "", allocator), rect = r, view = w.root, disabled = h.disabled})
		case .Container:
			h := (^Container_State)(w.ptr)
			if !scope_live(h.scope) do continue
			append(&out, Auto_Element{kind = .Control, type = "InkWell", rect = r, view = w.root})
		case .Scroll:
			h := (^Scroll_State)(w.ptr)
			off := g_backend.scroll_offset(h)
			append(&out, Auto_Element{kind = .Scrollable, type = "SingleChildScrollView", rect = r, view = w.root,
				scroll = {vertical = true, before = off, after = max(0, h.content.y - off - h.viewport.y)}})
		case .Canvas:
			h := (^Canvas_State)(w.ptr)
			if !scope_live(h.scope) do continue
			c := h.auto
			for it, i in c.items {
				ir := auto_intersect({o[0] + it.rect[0], o[1] + it.rect[1], it.rect[2], it.rect[3]}, r)
				if ir[2] <= 0 || ir[3] <= 0 do continue
				append(&out, Auto_Element{
					kind = it.kind, type = auto_str(c, it.strs[0], allocator), key = auto_str(c, it.strs[1], allocator),
					tooltip = auto_str(c, it.strs[2], allocator), text = auto_str(c, it.strs[3], allocator),
					value = it.value, scroll = it.scroll, rect = ir, view = w.root, canvas = h, seq = i,
				})
			}
		}
	}
	// Hit tests: the native view under the centre, then the barriers drawn over it on its canvas.
	// A canvas's items are contiguous in draw order, so its later barriers follow e.
	for &e, i in out {
		x, y := e.rect[0] + e.rect[2] / 2, e.rect[1] + e.rect[3] / 2
		// Drawn on a canvas that isn't a pointer target: shown on top is enough, a tap goes through.
		through := e.canvas != nil && canvas_passive((^Canvas_State)(e.canvas).canvas)
		hv := g_auto_backend.hit(x, y, e.kind != .Label && !through)
		e.hit = hv != nil && (hv == e.view || g_auto_backend.within(hv, e.view))
		if !e.hit || e.canvas == nil || e.kind == .Barrier do continue
		for b in out[i + 1:] {
			if b.canvas != e.canvas do break
			if b.kind == .Barrier && auto_inside(x, y, b.rect) {
				e.hit = false
				break
			}
		}
	}
	return out[:]
}

// Whether `inner` is part of `outer`, as Flutter's descendant finder asks: inside its view, or for
// an area of a canvas, drawn inside it on the same canvas.
automation_contains :: proc(outer, inner: ^Auto_Element) -> bool {
	if outer.canvas != nil {
		return inner.canvas == outer.canvas && auto_covers(outer.rect, inner.rect)
	}
	if outer.view == nil || inner.view == nil do return false
	return inner.view == outer.view || g_auto_backend.within(inner.view, outer.view)
}

// Taps at a window point as a click would: the canvas under it gets Down and Up there, a button
// or a bar button its click, an input the focus, a Container with on_tap (around a label too)
// its tap. False when nothing there takes a tap.
automation_tap :: proc(x, y: f64) -> bool {
	if !g_auto.on do return false
	hv := g_auto_backend.hit(x, y, true)
	if hv == nil do return false
	if g_auto_backend.chrome_tap(hv) do return true
	w, ok := auto_widget_above(hv)
	for ok && (w.kind == .Label || w.kind == .Scroll) do w, ok = auto_widget_above(g_auto_backend.parent(w.root)) // a tap row's
	if !ok do return false
	switch w.kind {
	case .Container:
		container_tap_notify((^Container_State)(w.ptr))
	case .Canvas:
		h := (^Canvas_State)(w.ptr)
		if h.canvas.on_pointer == nil do return false
		r, _ := g_auto_backend.rect(w.root)
		canvas_pointer_notify(h, .Down, x - r[0], y - r[1])
		canvas_pointer_notify(h, .Up, x - r[0], y - r[1])
	case .Button:
		b := (^Button_State)(w.ptr)
		if b.disabled do return false
		button_notify(b)
	case .Input:
		input_focus(handle_of((^Input_State)(w.ptr)))
	case .Toggle:
		h := (^Toggle_State)(w.ptr)
		if h.disabled do return false
		toggle_notify(h, h.toggle.kind == .Radio || !h.toggle.on)
		g_backend.toggle_update(h, {.On}) // a real click flips the control itself
	case .Select:
		return !(^Select_State)(w.ptr).disabled // opens the list; tester_select picks
	case .Slider:
		h := (^Slider_State)(w.ptr)
		if h.disabled do return false
		r, _ := g_auto_backend.rect(w.root)
		s := &h.slider
		v := s.min + (s.max - s.min) * clamp((x - r[0]) / max(r[2], 1), 0, 1)
		slider_notify(h, v, true)
		h.silent = true
		g_backend.slider_update(h, {.Value})
		h.silent = false
	case .Segmented:
		h := (^Segmented_State)(w.ptr)
		n := len(h.segmented.options)
		if h.disabled || n == 0 do return false
		r, _ := g_auto_backend.rect(w.root)
		segmented_notify(h, clamp(int((x - r[0]) / max(r[2], 1) * f64(n)), 0, n - 1))
		h.silent = true
		g_backend.segmented_update(h, {.Selected})
		h.silent = false
	case .Label, .Scroll:
		return false
	}
	return true
}

// A drag of (dx, dy) points from a window point over `ms`, as a finger moves: a canvas that
// scrolls takes it as touchpad scrolling (the content follows the finger), one with on_pointer as
// Down, Moves and Up; elsewhere the nearest Scroll around the point follows it vertically. The
// steps run on timers (about 60 a second); it returns at once, false when nothing there takes it.
automation_drag :: proc(x, y, dx, dy: f64, ms: int) -> bool {
	if !g_auto.on do return false
	hit := g_auto_backend.hit(x, y, true)
	w, ok := auto_widget_above(hit)
	if !ok do return false
	steps := max(1, ms * 60 / 1000)
	// A canvas that takes no pointer or scroll passes it on, as on every platform.
	passive := w.kind == .Canvas && (^Canvas_State)(w.ptr).canvas.on_pointer == nil && (^Canvas_State)(w.ptr).canvas.on_scroll == nil
	if w.kind != .Canvas || passive {
		s, found := auto_scroll_above(hit)
		if !found do return false
		sh := (^Scroll_State)(s.ptr)
		d := new(Auto_Drag, nv_heap())
		d^ = {sh = sh, serial = s.serial, from = g_backend.scroll_offset(sh), dx = dx, dy = dy, steps = steps, interval = max(1, ms / steps)}
		post_after_as(d.interval, auto_drag_step, d, "")
		return true
	}
	h := (^Canvas_State)(w.ptr)
	r, _ := g_auto_backend.rect(w.root)
	d := new(Auto_Drag, nv_heap())
	d^ = {h = h, serial = w.serial, x = x - r[0], y = y - r[1], dx = dx, dy = dy, steps = steps, interval = max(1, ms / steps), scroll = h.canvas.on_scroll != nil}
	if !d.scroll do canvas_pointer_notify(h, .Down, d.x, d.y)
	post_after_as(d.interval, auto_drag_step, d, "")
	return true
}

// Replaces the text of the input with the keyboard focus, as typing would (on_change follows).
// False without a focused input.
automation_enter_text :: proc(text: string) -> bool {
	if !g_auto.on do return false
	w, ok := auto_widget_of(g_auto_backend.focused())
	if !ok || w.kind != .Input do return false
	h := (^Input_State)(w.ptr)
	if !scope_live(h.scope) do return false
	input_set_text(handle_of(h), text)
	input_notify(h, h.input.on_change)
	return true
}

// The window as a PNG, `scale` image pixels per point (1 matches the snapshot's rects).
automation_png :: proc(scale: f64, allocator := context.allocator) -> (png: []u8, width, height: int, ok: bool) {
	if !g_auto.on do return
	return g_auto_backend.png(scale, allocator)
}
