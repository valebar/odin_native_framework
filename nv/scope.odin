#+private
package nv

import "base:intrinsics"
import "base:runtime"
import log "log"
import "core:mem"

// What a page (or a dialog's body) owns: an arena for the handles its widgets allocate, and the
// disposers that release what the handles hold outside it (native references, retained fonts and
// bitmaps, heap strings). Widgets belong to the scope that is current when they are created
// (`scope_current`): the top page's, which is the page being built during `build`, or a dialog's
// while its body is built.
//
// A scope dies after its native views: the backend calls `scope_retire` once the popped page's
// tree is really gone (after the slide on GTK and iOS, after DestroyWindow on Windows), and a
// retirement inside a callback waits until the outermost one returned, so a pop from a widget's own
// callback never frees the handle it is running on.
//
// A scope is detached as its page leaves the stack (before on_pop) or its dialog closes (before
// on_close): the app may then free what its widgets' callbacks reach, while the platform still
// shows the views (GTK's and iOS's slide, a queued layout). From then on the core delivers none of
// their callbacks (scope_live): no taps, edits, draws, list rows or tab switches.
@(private) Scope :: struct {
	arena:     Scope_Arena, // scope_arena.odin / scope_arena_web.odin
	disposers: ^Disposer, // most recent first: disposers run in reverse order, like `defer`
	detached:  bool,
	parent:    ^Scope, // a Scroll's built child's: the Scroll's scope, which destroys it (nil once replaced)
}

// Whether the widgets of `s` may still call the app: neither it nor a scope it is part of detached.
@(private)
scope_live :: proc "contextless" (s: ^Scope) -> bool {
	for p := s; p != nil; p = p.parent do if p.detached do return false
	return true
}

// Whether `s` is `of` or part of it.
@(private)
scope_within :: proc "contextless" (s, of: ^Scope) -> bool {
	for p := s; p != nil; p = p.parent do if p == of do return true
	return false
}

@(private) Disposer :: struct {
	next: ^Disposer,
	fn:   proc(data: rawptr),
	data: rawptr,
}

// The allocator the core keeps what outlives a callback in (handles' strings, downloads, timers,
// the scopes themselves), whatever the app's context.allocator is: the app's (set_allocator), else
// the heap, or on the web, where base:runtime has no heap_alloc, the wasm allocator.
@(private)
nv_heap :: proc() -> runtime.Allocator {
	if g_heap.procedure != nil do return g_heap
	when ODIN_OS == .JS do return runtime.default_wasm_allocator()
	else do return runtime.heap_allocator()
}

@(private) g_heap: runtime.Allocator

// Set while `dialog_present` builds a dialog's body, which belongs to the dialog, not the page.
@(private) g_scope_override: ^Scope

// Retired inside a callback; destroyed by the outermost `callback_exit`.
@(private) g_scopes_retired: [dynamic]^Scope

@(private)
scope_new :: proc() -> ^Scope {
	s := new(Scope, nv_heap()) // not the app's allocator: any context may destroy it
	scope_arena_init(&s.arena)
	return s
}

// A new scope inside `parent` (a pop detaches it too), current until the caller's block ends: a
// part of a page built anew (Scroll.build, a View_List row).
@(private, deferred_out = scope_child_end)
scope_child_begin :: proc(parent: ^Scope) -> (sc, outer: ^Scope) {
	sc = scope_new()
	sc.parent = parent
	outer = g_scope_override
	g_scope_override = sc
	return
}

@(private)
scope_child_end :: proc(_, outer: ^Scope) {
	g_scope_override = outer
}

// Takes such a part out: its widgets call the app no more, and it may outlive its parent (retired
// once its views are gone).
@(private)
scope_child_detach :: proc(sc: ^Scope) {
	sc.detached = true
	menu_close_scope(sc)
	sc.parent = nil
}

@(private)
scope_allocator :: proc(s: ^Scope) -> mem.Allocator {
	return scope_arena_allocator(&s.arena)
}

@(private)
scope_current :: proc(loc := #caller_location) -> ^Scope {
	if g_scope_override != nil do return g_scope_override
	assert(len(g_nav) > 0, "nv: widgets are created from inside nv.run", loc = loc)
	return g_nav[len(g_nav) - 1].scope
}

// Allocates a T in the current scope (and records the scope in a handle with a `scope` field).
@(private)
scope_new_in :: proc($T: typeid, loc := #caller_location) -> ^T {
	s := scope_current(loc)
	h := new(T, scope_allocator(s))
	when intrinsics.type_has_field(T, "scope") do h.scope = s
	return h
}

// The table behind Handle: a slot per live widget, page or dialog, reused through a free list. A
// released slot's generation goes up, so the handles made before no longer match it.
@(private) Slot :: struct {
	ptr:       rawptr, // nil while free
	gen:       u32,
	next_free: u32, // index + 1 of the next free slot, 0 = none
	view:      View, // the widget's view once `widget` made a Widget of it
	scope:     ^Scope, // the widget's scope (handle_new); nil for pages and dialogs
	type:      typeid, // the state's: List_State, Page_State, ..
	site:      runtime.Source_Code_Location, // where the app created it (push / dialog_show for pages and dialogs)
}
@(private) g_slots: [dynamic]Slot
@(private) g_slot_free: u32 // index + 1 of the first free slot, 0 = none

// A public widget's state: scope_new_in, with a handle that dies with its scope.
@(private)
handle_new :: proc($T: typeid, loc := #caller_location) -> ^T {
	s := scope_new_in(T, loc)
	s.slot = handle_make(s, T, loc)
	g_slots[s.slot.index].scope = scope_current()
	scope_on_dispose(slot_release_data, rawptr(uintptr(s.slot.index))) // registered first: runs after s's own disposers
	return s
}

// A state's slot. A state can't hold its own Handle(T) (a cycle), so it keeps this and handle_of
// makes the typed handle.
@(private) Slot_Id :: struct {
	index, gen: u32,
}

@(private)
handle_of :: proc "contextless" (s: ^$T) -> Handle(T) {
	return {s.slot.index, s.slot.gen}
}

// A slot for `p` (pages and dialogs, on the heap, release theirs where they are freed).
@(private)
handle_make :: proc(p: rawptr, type: typeid, site: runtime.Source_Code_Location) -> Slot_Id {
	if g_slots.allocator.procedure == nil do g_slots.allocator = nv_heap()
	i: u32
	if g_slot_free != 0 {
		i = g_slot_free - 1
		g_slot_free = g_slots[i].next_free
	} else {
		append(&g_slots, Slot{gen = 1})
		i = u32(len(g_slots) - 1)
	}
	g_slots[i].ptr, g_slots[i].next_free = p, 0
	g_slots[i].type, g_slots[i].site = type, site
	return {i, g_slots[i].gen}
}

@(private)
slot_release_data :: proc(data: rawptr) {
	slot_release(u32(uintptr(data)))
}

@(private)
slot_release :: proc(i: u32) {
	s := &g_slots[i]
	s.ptr, s.view, s.scope, s.type, s.site = nil, nil, nil, nil, {}
	s.gen += 1
	if s.gen == 0 do s.gen = 1 // 0 is the zero handle's
	s.next_free = g_slot_free
	g_slot_free = i + 1
}

// The state behind `h`, if it is still alive. A debug build names the public proc (`name`) that
// got a dead one, at `loc`, the app's call of it; the zero handle is quiet.
@(private)
handle_get :: proc(h: Handle($T), name: string, loc: runtime.Source_Code_Location) -> (^T, bool) {
	if h.gen != 0 && int(h.index) < len(g_slots) {
		s := g_slots[h.index]
		if s.gen == h.gen && s.ptr != nil do return (^T)(s.ptr), true
	}
	if ODIN_DEBUG && h.gen != 0 do log.warnf("nv.%s got a handle whose page or dialog is gone", name, location = loc)
	return nil, false
}

// handle_get without the debug note: for the core, which may hold handles it outlives.
@(private)
state :: proc(h: Handle($T)) -> ^T {
	if h.gen == 0 || int(h.index) >= len(g_slots) do return nil
	s := g_slots[h.index]
	return s.gen == h.gen ? (^T)(s.ptr) : nil
}

// Runs `fn(data)` when the current scope dies.
@(private)
scope_on_dispose :: proc(fn: proc(data: rawptr), data: rawptr) {
	scope_on_dispose_in(scope_current(), fn, data)
}

// Runs `fn(data)` when `s` dies, whichever scope is current.
@(private)
scope_on_dispose_in :: proc(s: ^Scope, fn: proc(data: rawptr), data: rawptr) {
	d := new(Disposer, scope_allocator(s))
	d^ = {s.disposers, fn, data}
	s.disposers = d
}

// Called by the backends once the scope's native views are gone.
@(private)
scope_retire :: proc(s: ^Scope) {
	if s == nil do return
	if g_callback_depth > 0 {
		if g_scopes_retired.allocator.procedure == nil do g_scopes_retired.allocator = nv_heap()
		append(&g_scopes_retired, s)
	} else {
		scope_destroy(s)
	}
}

@(private)
scope_destroy :: proc(s: ^Scope) {
	for d := s.disposers; d != nil; d = d.next do d.fn(d.data)
	s.disposers = nil
	scope_arena_destroy(&s.arena)
	free(s, nv_heap())
}

// Destroys the scopes retired while a callback was running; `callback_exit` calls it at depth 0.
// Only Native.on_dispose calls back into the app (bracketed); a disposer may retire more
// (nothing does today).
@(private)
scope_flush_retired :: proc() {
	for len(g_scopes_retired) > 0 {
		s := g_scopes_retired[0]
		ordered_remove(&g_scopes_retired, 0)
		scope_destroy(s)
	}
}
