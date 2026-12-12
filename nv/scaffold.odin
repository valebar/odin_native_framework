package nv

// Flutter's Scaffold, below the page's own bar (the AppBar is the Page: title, back button,
// actions): a body or a set of bottom tabs, a floating action button, a SnackBar and a Drawer.
// The core composes it from small native pieces (an overlay that stacks views over a base, a
// scrim, a round icon button, a tab bar, a one-shot timer) and the framework's own widgets (the
// SnackBar is a Container, the drawer panel another), so the backends only add those pieces:
//
//   outer overlay (only with a drawer): base = Column[inner overlay (flex 1), tab bar (flex 0)]
//     scrim (hidden; a tap closes the drawer), drawer panel (hidden; leading, full height)
//   inner overlay: base = the body, or with tabs an empty Container under the tab bodies
//     tab bodies (full size, all but one hidden), FAB (bottom trailing), SnackBar (bottom, full width, hidden)
//
// The tab bodies are overlay children rather than flex children of a Column: a Row / Column links
// the sizes of its flex children (exact weights), which a hidden child would have to break.
//
// Nothing animates yet: the drawer, the SnackBar and the tab bodies appear and disappear at once.

import "base:runtime"
import "core:strings"

// One bottom tab. The bodies of every tab are built up front and kept; only one is visible.
Tab :: struct {
	title: string, // copied
	icon:  Icon,
	body:  View,
}

// Flutter's FloatingActionButton: a round button in the accent color with an icon, or an extended
// one (icon and title, or only a title) when `title` is set. Floats over the body's bottom
// trailing corner and moves up while a SnackBar shows. An icon the platform has no image for shows
// Add's instead.
Fab :: struct {
	icon:     Icon,
	title:    string, // copied; "" = a round icon button
	on_click: proc(user: rawptr), // optional
	user:     rawptr,
}

// A short message at the bottom of the body, with an optional action button. One at a time: a new
// one replaces the one showing. It hides after `duration_ms` or when the action is clicked. Each
// "\n" in the message starts another line and makes it 20 taller (48 for one line, 68 for two, as
// Material's); lines don't wrap, a longer one is cut (Android's TextView wraps it).
Snackbar :: struct {
	message:     string, // copied
	action:      string, // copied; "" = no button
	on_action:   proc(user: rawptr), // optional; the SnackBar is already hidden
	user:        rawptr,
	duration_ms: int, // 4000 when 0
	color:       Color, // the background; alpha 0 = the default dark grey
}

Scaffold :: struct {
	body:   View,  // shown when `tabs` is empty
	tabs:   []Tab, // copied; with tabs, a bottom bar switches between their bodies
	tab:    int,   // the initially selected tab
	on_tab: proc(user: rawptr, index: int), // optional; after the selected tab changed
	fab:    Fab,   // shown when fab.icon != .None or fab.title != ""
	drawer: View,  // optional; the root page's bar gets a menu button that opens it (Flutter's hamburger)
	user:   rawptr,
}

Scaffold_Handle :: Handle(Scaffold_State)

@(private) Scaffold_State :: struct {
	slot: Slot_Id,
	scaffold:     Scaffold, // scaffold.tabs is not kept (see tabbar)
	ctx:          runtime.Context,
	root:         View, // the outer view, embedded by the app (the page's build returns it)
	inner, outer: ^Overlay_Handle, // outer is nil without a drawer
	bodies:       []View, // the tab bodies, or nil
	tab:          int,
	tabbar:       ^Tabbar_Handle, // nil without tabs
	fab:          ^Fab_Handle,    // nil without a FAB
	snack:        ^Container_State,
	snack_label:  ^Label_State,
	snack_button: ^Button_State,
	snack_action: proc(user: rawptr),
	snack_user:   rawptr,
	snack_shown:  bool,
	snack_number: int, // of the last one shown
	snack_timer:  ^Timer,
	panel:        ^Container_State, // the drawer panel, nil without a drawer
	drawer_open:  bool,
	drawer_hidden: bool, // scaffold_set_drawer_hidden
	prev, next:   ^Scaffold_State,  // g_scaffolds, with a drawer only
}

// Every live scaffold with a drawer, so theme_notify can recolor the panels (an open one too).
// Linked through the handles, like g_progress; scaffold_dispose unlinks.
@(private) g_scaffolds: ^Scaffold_State

// Where an overlay child sits (see Stack_Child): `sizes` children count toward the overlay's
// natural size (the largest of them, margins included, and the base). A Stack's children all do;
// the Scaffold's FAB, SnackBar and drawer don't, so they never set a minimum page size (Android's
// FrameLayout counts every child, and on Apple a Fill axis is pinned by required edge equalities,
// so a hidden tab body, the SnackBar's width and the drawer's height still count there: the
// Scaffold is always stretched, so only the minimum shows).
@(private) Overlay_Place :: struct {
	h, v:          Align,
	margin:        Insets,
	width, height: f64,
	sizes:         bool,
}

// A native container whose `base` fills it, with children stacked above it in add order. The
// backend makes `root` in overlay_init; `overlay_scrim_init` adds a dimming child that takes the
// pointer (the dialog's scrim, but a tap reports through overlay_scrim_notify).
@(private) Overlay_Handle :: struct {
	ctx:      runtime.Context,
	base:     View,
	root:     View,
	native:   rawptr, // backend data
	scrim:    View,   // set by overlay_scrim_init
	node:     ^Node,  // the core's (overlay_put)
	on_scrim: proc(user: rawptr),
	user:     rawptr,
}

@(private) Fab_Handle :: struct {
	fab:     Fab, // fab.title is an owned copy (heap)
	scaffold: ^Scaffold_State,
	scope:   ^Scope,
	ctx:     runtime.Context,
	root:    View,
	control: rawptr, // NSButton* / UIButton* / ImageButton or Button / GtkButton* / the push button in the NVFab
	target:  rawptr, // target / listener, where the platform needs one
}

@(private) Tabbar_Handle :: struct {
	tabs:     []Tab, // titles are owned copies (heap); bodies are not used by the backends
	scope:    ^Scope,
	selected: int,
	ctx:      runtime.Context,
	root:     View,
	control:  rawptr, // NSSegmentedControl* / UITabBar* / LinearLayout / GtkBox* / NVTabbar HWND
	target:   rawptr, // delegate / listeners, where the platform needs them
	items:    rawptr, // backend per-tab data
	scaffold: ^Scaffold_State,
}

// A one-shot main-thread timer: the backend's _post_delayed calls timer_fire after `ms`. Heap
// memory (the backend outlives any scope), freed by timer_fire; a cancelled timer still fires but
// does nothing, like a detached Image_Fetch.
@(private) Timer :: struct {
	fn:        proc(user: rawptr),
	user:      rawptr,
	cancelled: bool,
	ctx:       runtime.Context,
	noun:      string, // "post_main" / "post_after" (not nv's own timers), for the log
}

@(private) SNACK_HEIGHT :: 48
@(private) SNACK_LINE   :: 20 // per line after the first
@(private) SNACK_MARGIN :: 8
@(private) FAB_MARGIN   :: 16
@(private) DRAWER_WIDTH :: 304
@(private) SNACK_COLOR  :: Color{0.2, 0.2, 0.2, 1}

// Makes the page's scaffold; call it from the page's `build` and return `view(h)`. One per
// page; the views in `body`, the tab bodies and `drawer` belong to it.
scaffold_create :: proc(s: Scaffold, loc := #caller_location) -> Scaffold_Handle {
	assert(g_nav_building > 0 && g_scope_override == nil, "nv.scaffold_create belongs in a page's build", loc = loc)
	page := g_nav[len(g_nav) - 1]
	assert(page.scaffold == nil, "nv: one scaffold per page", loc = loc)
	h := handle_new(Scaffold_State, loc)
	h.scaffold = s
	h.scaffold.tabs = nil
	h.ctx = context
	page.scaffold = h
	scope_on_dispose(scaffold_dispose, h)

	if len(s.tabs) > 0 {
		h.tab = clamp(s.tab, 0, len(s.tabs) - 1)
		h.bodies = make([]View, len(s.tabs), scope_allocator(scope_current()))
		h.inner = overlay_new(view(container_create({})))
		for t, i in s.tabs {
			assert(t.body != nil, "nv.scaffold_create: every tab has a body", loc = loc)
			h.bodies[i] = t.body
			overlay_put(h.inner, t.body, {h = .Fill, v = .Fill, sizes = true}, true)
			if i != h.tab do view_hide(t.body, true)
		}
	} else {
		assert(s.body != nil, "nv.scaffold_create: a body or tabs", loc = loc)
		h.inner = overlay_new(s.body)
	}

	if s.fab.icon != .None || s.fab.title != "" {
		h.fab = scope_new_in(Fab_Handle)
		h.fab.fab = s.fab
		h.fab.scaffold = h
		h.fab.fab.title = strings.clone(s.fab.title, nv_heap())
		h.fab.ctx = context
		scope_on_dispose(fab_dispose, h.fab)
		g_backend.fab_init(h.fab)
		node_new_measured(h.fab.root)
		overlay_put(h.inner, h.fab.root, scaffold_fab_place(h), true)
	}

	h.snack_label = state(label_create({style = {color = {1, 1, 1, 1}}}))
	h.snack_button = state(button_create({on_click = scaffold_snack_clicked, user = h}, loc))
	row := row_create({{h.snack_label.root, 1}, {h.snack_button.root, 0}}, spacing = 8)
	top, bottom := container_create({}), container_create({}) // centre the row in the fixed height
	h.snack = state(container_create({
		child  = view(column_create({{view(top), 1}, {view(row), 0}, {view(bottom), 1}})),
		color  = SNACK_COLOR, radius = 4, height = SNACK_HEIGHT, padding = {16, 0, 8, 0},
	}))
	overlay_put(h.inner, h.snack.root, scaffold_snack_place(h), true)
	view_hide(h.snack.root, true)

	root := h.inner.root
	if len(s.tabs) > 0 {
		h.tabbar = scope_new_in(Tabbar_Handle)
		h.tabbar.tabs = make([]Tab, len(s.tabs), scope_allocator(scope_current()))
		for t, i in s.tabs {
			h.tabbar.tabs[i] = t
			h.tabbar.tabs[i].title = strings.clone(t.title, nv_heap())
		}
		h.tabbar.selected = h.tab
		h.tabbar.ctx = context
		h.tabbar.scaffold = h
		scope_on_dispose(tabbar_dispose, h.tabbar)
		g_backend.tabbar_init(h.tabbar)
		node_new_measured(h.tabbar.root)
		root = state(column_create({{root, 1}, {h.tabbar.root, 0}})).root
	}

	if s.drawer != nil {
		h.outer = overlay_new(root)
		h.outer.on_scrim, h.outer.user = scaffold_scrim_tapped, h
		g_backend.overlay_scrim_init(h.outer)
		if h.outer.scrim != nil { // nil when the backend couldn't make one (it logs why)
			node_new(h.outer.scrim, Node_Leaf{})
			node_overlay_place(h.outer.node, h.outer.scrim, {h = .Fill, v = .Fill}, true) // the backend added it
			view_hide(h.outer.scrim, true)
		}
		h.panel = state(container_create({child = s.drawer, color = theme_palette().background}))
		overlay_put(h.outer, h.panel.root, {h = .Start, v = .Fill, width = DRAWER_WIDTH}, true)
		view_hide(h.panel.root, true)
		root = h.outer.root
		h.next = g_scaffolds
		if g_scaffolds != nil do g_scaffolds.prev = h
		g_scaffolds = h
	}
	h.root = root
	return handle_of(h)
}

@(private)
scaffold_view :: proc(handle: Scaffold_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}

// Selects a tab (out-of-range indexes are ignored) and calls `on_tab`.
scaffold_set_tab :: proc(handle: Scaffold_Handle, index: int, loc := #caller_location) {
	h, ok := handle_get(handle, "scaffold_set_tab", loc)
	if !ok do return
	if h.tabbar == nil || index < 0 || index >= len(h.bodies) || index == h.tab do return
	scaffold_switch(h, index)
	h.tabbar.selected = index
	g_backend.tabbar_select(h.tabbar)
	if h.scaffold.on_tab != nil {
		callback_in(h.slot, "on_tab")
		h.scaffold.on_tab(h.scaffold.user, index)
	}
}

// The scrim keeps the pointer off the page and the page is disabled, so the keyboard can't reach
// it either, as under a modal dialog.
scaffold_open_drawer :: proc(handle: Scaffold_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "scaffold_open_drawer", loc)
	if !ok do return
	if h.panel == nil || h.drawer_open do return
	h.drawer_open = true
	g_backend.view_set_enabled(h.outer.base, false)
	view_hide(h.outer.scrim, false)
	view_hide(h.panel.root, false)
}

scaffold_close_drawer :: proc(handle: Scaffold_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "scaffold_close_drawer", loc)
	if !ok do return
	if h.panel == nil || !h.drawer_open do return
	h.drawer_open = false
	view_hide(h.panel.root, true)
	view_hide(h.outer.scrim, true)
	g_backend.view_set_enabled(h.outer.base, true)
}

// Hides (or shows again) the root bar's menu button and closes an open drawer: the drawer can't
// be opened while hidden.
scaffold_set_drawer_hidden :: proc(handle: Scaffold_Handle, hidden: bool, loc := #caller_location) {
	h, ok := handle_get(handle, "scaffold_set_drawer_hidden", loc)
	if !ok do return
	if h.panel == nil || h.drawer_hidden == hidden do return
	h.drawer_hidden = hidden
	if hidden do scaffold_close_drawer(handle)
	for e in g_nav do if e.scaffold == h do g_backend.nav_chrome_changed(e, {.Menu})
}

// Shows a SnackBar over the bottom of the body, replacing the one showing. Returns its number
// (scaffold_snackbar_shown), 0 for a dead handle.
scaffold_show_snackbar :: proc(handle: Scaffold_Handle, s: Snackbar, loc := #caller_location) -> (number: int) {
	h, ok := handle_get(handle, "scaffold_show_snackbar", loc)
	if !ok do return
	label_set_text(handle_of(h.snack_label), s.message)
	button_set_title(handle_of(h.snack_button), s.action)
	color := s.color.a > 0 ? s.color : SNACK_COLOR
	if h.snack.container.color != color do container_set_color(handle_of(h.snack), color)
	view_hide(h.snack_button.root, s.action == "")
	height := f64(SNACK_HEIGHT + SNACK_LINE * strings.count(s.message, "\n"))
	resized := height != h.snack.container.height
	if resized {
		container_set_size(handle_of(h.snack), 0, height)
		overlay_put(h.inner, h.snack.root, scaffold_snack_place(h), false)
	}
	h.snack_action, h.snack_user = s.on_action, s.user
	if h.snack_timer != nil do h.snack_timer.cancelled = true
	h.snack_timer = timer_start(s.duration_ms > 0 ? s.duration_ms : 4000, scaffold_snack_expired, h)
	h.snack_number += 1
	number = h.snack_number
	if h.snack_shown && !resized do return
	if !h.snack_shown {
		h.snack_shown = true
		view_hide(h.snack.root, false)
	}
	if h.fab != nil do overlay_put(h.inner, h.fab.root, scaffold_fab_place(h), false)
	return
}

// The number scaffold_show_snackbar gave the SnackBar showing, 0 when none shows.
scaffold_snackbar_shown :: proc(handle: Scaffold_Handle, loc := #caller_location) -> int {
	h, ok := handle_get(handle, "scaffold_snackbar_shown", loc)
	return ok && h.snack_shown ? h.snack_number : 0
}

scaffold_hide_snackbar :: proc(handle: Scaffold_Handle, loc := #caller_location) {
	h, ok := handle_get(handle, "scaffold_hide_snackbar", loc)
	if !ok do return
	if !h.snack_shown do return
	h.snack_shown = false
	if h.snack_timer != nil do h.snack_timer.cancelled = true
	h.snack_timer = nil
	h.snack_action, h.snack_user = nil, nil
	view_hide(h.snack.root, true)
	if h.fab != nil do overlay_put(h.inner, h.fab.root, scaffold_fab_place(h), false)
}

// Never touches the page: it may be freed by now (nav_detach_scaffold already cut the link).
@(private)
scaffold_dispose :: proc(data: rawptr) {
	h := (^Scaffold_State)(data)
	if h.snack_timer != nil do h.snack_timer.cancelled = true
	if h.panel == nil do return
	if h.prev != nil do h.prev.next = h.next
	else do g_scaffolds = h.next
	if h.next != nil do h.next.prev = h.prev
}

// After a light / dark flip (theme_notify).
@(private)
scaffold_recolor :: proc() {
	for s := g_scaffolds; s != nil; s = s.next do container_set_color(handle_of(s.panel), theme_palette().background)
}

@(private)
scaffold_fab_place :: proc(h: ^Scaffold_State) -> Overlay_Place {
	bottom: f64 = FAB_MARGIN
	if h.snack_shown do bottom += h.snack.container.height + SNACK_MARGIN
	return {h = .End, v = .End, margin = {0, 0, FAB_MARGIN, bottom}}
}

@(private)
scaffold_snack_place :: proc(h: ^Scaffold_State) -> Overlay_Place {
	return {h = .Fill, v = .End, margin = insets_all(SNACK_MARGIN), height = h.snack.container.height}
}

@(private)
scaffold_switch :: proc(h: ^Scaffold_State, index: int) {
	view_hide(h.bodies[h.tab], true)
	view_hide(h.bodies[index], false)
	h.tab = index
}

@(private)
scaffold_snack_clicked :: proc(user: rawptr) {
	h := (^Scaffold_State)(user)
	cb, u := h.snack_action, h.snack_user
	scaffold_hide_snackbar(handle_of(h))
	if cb != nil do cb(u)
}

@(private)
scaffold_snack_expired :: proc(user: rawptr) {
	h := (^Scaffold_State)(user)
	h.snack_timer = nil // timer_fire frees it
	scaffold_hide_snackbar(handle_of(h))
}

@(private)
scaffold_scrim_tapped :: proc(user: rawptr) {
	scaffold_close_drawer(handle_of((^Scaffold_State)(user)))
}

// The top page's open drawer, which a back button / key closes before it pops anything.
@(private)
scaffold_top_drawer :: proc "contextless" () -> ^Scaffold_State {
	if len(g_nav) == 0 do return nil
	s := g_nav[len(g_nav) - 1].scaffold
	return s != nil && s.drawer_open ? s : nil
}

// Whether the page's bar shows the leading menu button: like Flutter, on a page with a drawer and
// no back button, unless the drawer is hidden. Contextless for the Win32 layout code.
@(private)
nav_shows_menu :: proc "contextless" (e: ^Page_State) -> bool {
	return len(g_nav) == 1 && e == g_nav[0] && e.scaffold != nil && e.scaffold.panel != nil && !e.scaffold.drawer_hidden
}

// Called by the backends when the bar's menu button was clicked. Ignored while a modal dialog is up.
@(private)
nav_menu_notify :: proc() {
	if len(g_nav) == 0 || dialog_top_modal() != nil do return
	s := g_nav[len(g_nav) - 1].scaffold
	if s == nil || s.drawer_hidden do return
	callback_enter()
	defer callback_exit()
	if s.drawer_open do scaffold_close_drawer(handle_of(s))
	else do scaffold_open_drawer(handle_of(s))
}

@(private)
overlay_new :: proc(base: View) -> ^Overlay_Handle {
	o := scope_new_in(Overlay_Handle)
	o.base = base
	o.ctx = context
	g_backend.overlay_init(o)
	layers := make([dynamic]Node_Layer, scope_allocator(scope_current()))
	o.node = node_new(o.root, Node_Overlay{node_of(base), layers})
	return o
}

// Adds `child` above the overlay's others (`add`) or places it again, for the core and the backend.
@(private)
overlay_put :: proc(o: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool) {
	node_overlay_place(o.node, child, place, add)
	g_backend.overlay_place(o, child, place, add)
}

// Hides or shows a view, for the core and the backend.
@(private)
view_hide :: proc(v: View, hidden: bool) {
	node_set_hidden(v, hidden)
	g_backend.view_set_hidden(v, hidden)
}

// Called by the backends when the scrim was tapped.
@(private)
overlay_scrim_notify :: proc(h: ^Overlay_Handle) {
	if h.on_scrim == nil do return
	callback_enter()
	defer callback_exit()
	h.on_scrim(h.user)
}

@(private)
fab_dispose :: proc(data: rawptr) {
	delete((^Fab_Handle)(data).fab.title, nv_heap())
}

// Called by the backends when the FAB was clicked.
@(private)
fab_notify :: proc(h: ^Fab_Handle) {
	if h.fab.on_click == nil || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	callback_in(h.scaffold.slot, "FAB on_click")
	h.fab.on_click(h.fab.user)
}

@(private)
tabbar_dispose :: proc(data: rawptr) {
	for t in (^Tabbar_Handle)(data).tabs do delete(t.title, nv_heap())
}

// Called by the backends when the user selected tab `index` (the native bar already shows it).
@(private)
tabbar_notify :: proc(h: ^Tabbar_Handle, index: int) {
	s := h.scaffold
	if index < 0 || index >= len(s.bodies) || index == s.tab || !scope_live(h.scope) do return
	callback_enter()
	defer callback_exit()
	h.selected = index
	scaffold_switch(s, index)
	if s.scaffold.on_tab != nil {
		callback_in(s.slot, "on_tab")
		s.scaffold.on_tab(s.scaffold.user, index)
	}
}

@(private)
timer_start :: proc(ms: int, fn: proc(user: rawptr), user: rawptr) -> ^Timer {
	t := new(Timer, nv_heap())
	t^ = {fn = fn, user = user, ctx = context}
	g_backend.post_delayed(ms, t)
	return t
}

// Called by the backends on the main thread once the timer's time is up.
@(private)
timer_fire :: proc "contextless" (t: ^Timer) {
	context = t.ctx
	if !t.cancelled {
		callback_enter()
		if t.noun != "" {
			callback_in_other(t.noun, "callback")
			t.fn(t.user)
		} else {
			t.fn(t.user)
		}
		callback_exit()
	}
	free(t, nv_heap())
}
