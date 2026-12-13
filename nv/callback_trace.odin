#+private
package nv

// The callbacks nv is running for the app, innermost last, so a warning, an error or a failed
// assert in one says which (callback_context). The core pushes a frame where it calls the app;
// `callback_in` pops at the end of the caller's scope. Per thread: callbacks run on the main
// thread, so a worker's log line has none. A frame names its widget, page or dialog by slot, read
// only when something is logged; the rest is copied, as it may go during the call.

import "base:runtime"
import "core:fmt"
import "core:strings"

Callback_Frame :: struct {
	slot:     Slot_Id, // the widget, page or dialog called for; {} for none
	event:    string,  // literal: "on_click", "build"
	noun:     string,  // literal, for a frame without a slot: "action", "post_main"
	site:     runtime.Source_Code_Location, // without a slot: where the app asked for it
	name:     [64]u8,  // without a slot: an action's title, a URL (cut)
	name_len: u8,
}

CALLBACK_FRAMES :: 16

@(thread_local) g_cb_frames: [CALLBACK_FRAMES]Callback_Frame
@(thread_local) g_cb_depth: int // may pass CALLBACK_FRAMES: the deeper frames are not kept

// nv's own files: a post or request from there has no site of the app's.
NV_DIR :: #directory

@(deferred_none = callback_out)
callback_in :: proc "contextless" (slot: Slot_Id, event: string) {
	if g_cb_depth < CALLBACK_FRAMES do g_cb_frames[g_cb_depth] = {slot = slot, event = event}
	g_cb_depth += 1
}

@(deferred_none = callback_out)
callback_in_other :: proc "contextless" (noun, event: string, name := "", site := runtime.Source_Code_Location{}) {
	if g_cb_depth < CALLBACK_FRAMES {
		f := &g_cb_frames[g_cb_depth]
		f.slot, f.event, f.noun, f.site = {}, event, noun, site
		f.name_len = u8(copy(f.name[:], name))
	}
	g_cb_depth += 1
}

callback_out :: proc "contextless" () {
	g_cb_depth -= 1
}

@(init)
callback_trace_init :: proc "contextless" () {
	g_log_callback_context = callback_context_write
}

// `loc`, unless it is one of nv's own files.
app_site :: proc(loc: runtime.Source_Code_Location) -> runtime.Source_Code_Location {
	return strings.has_prefix(loc.file_path, NV_DIR) ? {} : loc
}

// "in button "Save" on_click (settings.odin:88, page "Settings"); from page "Home" build"; false
// and nothing outside a callback. A fixed builder drops what doesn't fit.
callback_context_write :: proc(b: ^strings.Builder) -> bool {
	if g_cb_depth == 0 do return false
	n := min(g_cb_depth, CALLBACK_FRAMES)
	first := true
	if g_cb_depth > n {
		fmt.sbprintf(b, "in %d more nested callbacks", g_cb_depth - n)
		first = false
	}
	for i := n - 1; i >= 0; i -= 1 {
		strings.write_string(b, first ? "in " : "; from ")
		first = false
		callback_frame_describe(b, &g_cb_frames[i])
	}
	return true
}

callback_frame_describe :: proc(b: ^strings.Builder, f: ^Callback_Frame) {
	if f.noun != "" {
		strings.write_string(b, f.noun)
		if f.name_len > 0 do fmt.sbprintf(b, " %q", string(f.name[:f.name_len]))
		if f.event != "" do fmt.sbprintf(b, " %s", f.event)
		if f.site.line != 0 {
			strings.write_string(b, " (")
			site_write(b, f.site)
			strings.write_byte(b, ')')
		}
		return
	}
	s := slot_alive(f.slot)
	if s == nil {
		fmt.sbprintf(b, "%s of a widget that is gone", f.event)
		return
	}
	noun, name := slot_noun(s)
	strings.write_string(b, noun)
	if name != "" do fmt.sbprintf(b, " %q", name)
	fmt.sbprintf(b, " %s", f.event)
	owner, owner_title := scope_owner(s.scope)
	if s.site.line == 0 && owner == "" do return
	strings.write_string(b, " (")
	if s.site.line != 0 do site_write(b, s.site)
	if owner != "" {
		if s.site.line != 0 do strings.write_string(b, ", ")
		fmt.sbprintf(b, "%s %q", owner, owner_title)
	}
	strings.write_byte(b, ')')
}

slot_alive :: proc(id: Slot_Id) -> ^Slot {
	if id.gen == 0 || int(id.index) >= len(g_slots) do return nil
	s := &g_slots[id.index]
	return s.gen == id.gen && s.ptr != nil ? s : nil
}

// What the slot holds, and its title where it has one.
slot_noun :: proc(s: ^Slot) -> (noun, name: string) {
	switch s.type {
	case Page_State:      return "page", (^Page_State)(s.ptr).page.title
	case Dialog_State:    return "dialog", (^Dialog_State)(s.ptr).dialog.title
	case Button_State:    return "button", (^Button_State)(s.ptr).button.title
	case Input_State:     return "input", ""
	case List_State:      return "list", ""
	case Canvas_State:    return "canvas", ""
	case Layout_State:    return "layout", ""
	case Scaffold_State:  return "scaffold", ""
	}
	return "widget", ""
}

// The page or dialog a widget's scope belongs to, while it is shown.
scope_owner :: proc(sc: ^Scope) -> (kind, title: string) {
	sc := sc
	for sc != nil && sc.parent != nil do sc = sc.parent // a Scroll child's: the page's or dialog's
	if sc == nil do return
	for e in g_nav do if e.scope == sc do return "page", e.page.title
	for d in g_dialogs do if d.scope == sc do return "dialog", d.dialog.title
	return
}

// "settings.odin:88"
site_write :: proc(b: ^strings.Builder, loc: runtime.Source_Code_Location) {
	file := loc.file_path
	if i := strings.last_index_any(file, "/\\"); i >= 0 do file = file[i + 1:]
	fmt.sbprintf(b, "%s:%d", file, loc.line)
}
