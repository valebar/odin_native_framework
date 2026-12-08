#+build js
#+private
package nv

// Web scaffold backend. The overlay is a div whose children the core places, in add order (the
// paint order). The scrim and the FAB report a
// click; the tab bar is a row of buttons; the timer is setTimeout. Hidden is `display: none`, and
// a disabled subtree is `inert` (no pointer, focus or keyboard).

import "core:fmt"

@(private)
_view_set_hidden :: proc(v: View, hidden: bool) {
	js_hidden(web_id(v), b32(hidden))
}

@(private)
_view_set_enabled :: proc(v: View, enabled: bool) {
	js_inert(web_id(v), b32(!enabled))
}

@(private)
_overlay_init :: proc(h: ^Overlay_Handle) {
	root := web_create("div", "nv-overlay")
	h.root = web_view(root)
	js_append(root, web_id(h.base))
}

// The core places the child (node.odin); the DOM order is the paint order.
@(private)
_overlay_place :: proc(h: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool) {
	if add do js_append(web_id(h.root), web_id(child))
}

@(private)
_overlay_scrim_init :: proc(h: ^Overlay_Handle) {
	scrim := web_create("div", "nv-scrim")
	js_listen(scrim, .Scrim, h, 0)
	js_append(web_id(h.root), scrim)
	h.scrim = web_view(scrim)
}

// A round icon button, or an extended one with the title; an icon-less round FAB shows Add.
@(private)
_fab_init :: proc(h: ^Fab_Handle) {
	f := &h.fab
	b := web_create("button", f.title == "" ? "nv-fab nv-round" : "nv-fab")
	js_attr(b, "type", "button")
	icon := f.icon
	if f.title == "" {
		if icon == .None do icon = .Add
		js_attr(b, "aria-label", fmt.tprint(icon))
	}
	if icon != .None do js_icon(b, i32(icon))
	if f.title != "" {
		text := web_create("span")
		js_text(text, f.title)
		js_append(b, text)
	}
	js_listen(b, .Fab, h, 0)
	h.root = web_view(b)
	h.control = rawptr(uintptr(b))
}

// The tab buttons in tab order (Tabbar_Handle.items, in the scope's arena).
@(private)
_tabbar_init :: proc(h: ^Tabbar_Handle) {
	bar := web_create("nav", "nv-tabbar")
	buttons := make([]Web_Id, len(h.tabs), scope_allocator(scope_current()))
	for t, i in h.tabs {
		b := web_create("button", "nv-tab")
		js_attr(b, "type", "button")
		if t.icon != .None do js_icon(b, i32(t.icon))
		title := web_create("span")
		js_text(title, t.title)
		js_append(b, title)
		js_listen(b, .Tab, h, i32(i))
		js_append(bar, b)
		buttons[i] = b
	}
	h.items = raw_data(buttons)
	h.root = web_view(bar)
	h.control = rawptr(uintptr(bar))
	_tabbar_select(h)
}

@(private)
_tabbar_select :: proc(h: ^Tabbar_Handle) {
	buttons := ([^]Web_Id)(h.items)
	for i in 0..<len(h.tabs) do js_class(buttons[i], "nv-selected", i == h.selected)
}

// The bar shows the new tab before on_tab runs (which may pop the page).
@(private)
web_tab_clicked :: proc(h: ^Tabbar_Handle, index: int) {
	if index == h.scaffold.tab do return
	buttons := ([^]Web_Id)(h.items)
	for i in 0..<len(h.tabs) do js_class(buttons[i], "nv-selected", i == index)
	tabbar_notify(h, index)
}

@(private)
_post_delayed :: proc(ms: int, t: ^Timer) {
	js_timeout(i32(max(ms, 0)), t)
}

// The web has no threads: every caller is on the main thread already.
@(private)
_post_timer :: proc(t: ^Timer) {
	js_timeout(0, t)
}
