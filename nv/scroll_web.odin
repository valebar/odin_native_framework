#+build js
#+private
package nv

// Web Scroll backend: an `overflow-y: auto` div around a content div the core sizes, with the
// child; the browser scrolls it and clamps scrollTop. With on_refresh nv.js follows a touch drag
// down from the top for the pull (js_scroll_pull).

@(private = "file") g_scroll_bar: Maybe(f64)

@(private)
_scroll_init :: proc(h: ^Scroll_State) {
	root := web_create("div", "nv-scroll")
	content := web_create("div", "nv-scroll-content")
	js_append(content, web_id(h.scroll.child))
	js_append(root, content)
	h.native = rawptr(uintptr(content))
	h.root = web_view(root)
	if h.scroll.on_refresh != nil do js_scroll_pull(root, h)
}

_scroll_set_child :: proc(h: ^Scroll_State, old: View, old_scope: ^Scope) {
	content := Web_Id(uintptr(h.native))
	js_clear(content) // old's ids go with its scope
	js_append(content, web_id(h.scroll.child))
	scope_retire(old_scope)
}

@(private)
_scroll_update :: proc(h: ^Scroll_State, parts: Scroll_Parts) {
	if .Content in parts do js_place(Web_Id(uintptr(h.native)), 0, 0, h.content.x, h.content.y)
	if .Offset in parts do js_prop_set(web_id(h.root), "scrollTop", h.offset)
}

@(private)
_scroll_offset :: proc(h: ^Scroll_State) -> f64 {
	return js_prop_get(web_id(h.root), "scrollTop")
}

// A classic bar's width (0 where bars overlay: phones, macOS), measured once on a probe.
@(private)
_scroll_bar_width :: proc() -> f64 {
	if w, ok := g_scroll_bar.?; ok do return w
	probe := js_create("div", "nv-scroll-probe")
	js_append(js_app(), probe)
	w := js_prop_get(probe, "offsetWidth") - js_prop_get(probe, "clientWidth")
	js_release(probe)
	g_scroll_bar = w
	return w
}
