#+build linux:default
#+private
package nv

// The core's layout on GTK: a holder (gx_holder_new: GTK 4 a box with a custom layout, GTK 3 an
// NvHolder, a GtkFixed) asks for no size of its own and allocates each child at the frame the core
// last gave it (its node's `placed`), at least at the child's minimum; view_place only queues the
// holder's allocation. A page's root sits in a holder host (nav_linux.odin) whose allocation
// reports the page's size. A dialog body and a bar view are sized by their parents
// (dialog_linux.odin, nav_linux.odin).

import "core:math"

_view_place :: proc(v: View, r: Rect) {
	if dialog_body_place(v, r) || nav_bar_view_place(v, r) do return
	if parent := gtk_widget_get_parent((^GtkWidget)(v)); parent != nil do gtk_widget_queue_allocate(parent)
}

// The natural size, without a size request the backend set (a bar view's).
_view_measure :: proc(v: View) -> [2]f64 {
	theme_css_flush() // a new style class may set the font
	w := (^GtkWidget)(v)
	rw, rh: i32
	gtk_widget_get_size_request(w, &rw, &rh)
	if rw >= 0 || rh >= 0 do gtk_widget_set_size_request(w, -1, -1)
	_, nw := gx_measure(w, .Horizontal, -1)
	_, nh := gx_measure(w, .Vertical, -1)
	if rw >= 0 || rh >= 0 do gtk_widget_set_size_request(w, rw, rh)
	return {f64(nw), f64(nh)}
}

// A holder's child's frame in px (0 × 0 until the core placed it).
holder_child_rect :: proc(child: ^GtkWidget) -> (x, y, w, h: i32) {
	n := g_nodes[View(child)]
	if n == nil do return
	r, ok := n.placed.?
	if !ok do return
	return gtk_px_rect(r)
}

// Edges rounded to whole px, a half up whatever the float noise.
gtk_px_rect :: proc(r: Rect) -> (x, y, w, h: i32) {
	snap :: proc(v: f64) -> i32 { return i32(math.floor(v + 0.5 + 1e-6)) }
	x, y = snap(r.x), snap(r.y)
	return x, y, snap(r.x + r.w) - x, snap(r.y + r.h) - y
}

// A holder's allocation: a page host's ("nv-page") is its page's size.
holder_allocated :: proc(w: ^GtkWidget, width, height: i32) {
	e := (^Page_State)(g_object_get_data(w, "nv-page"))
	if e == nil do return
	for p in g_nav {
		if p == e {
			nav_layout_notify(e, f64(width), f64(height))
			return
		}
	}
}
