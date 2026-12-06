#+build linux:default
#+private
package nv

// GTK tooltips: the canvas answers query-tooltip with the area under the pointer (its text and
// its rect as the tip area, so GTK asks again once the pointer leaves it); GTK runs the delay and
// hides it on a press, a scroll or the pointer leaving. A view's own is gtk_widget_set_tooltip_text.
// No bubble: GTK's touch screens get the same tooltips GTK shows them.

import "core:strings"

canvas_tooltips_connect :: proc(h: ^Canvas_Handle, area: ^GtkWidget) {
	gtk_widget_set_has_tooltip(area, true)
	g_signal_connect(area, "query-tooltip", rawptr(on_canvas_query_tooltip), h)
}

on_canvas_query_tooltip :: proc "c" (_: ^GtkWidget, x, y: i32, keyboard: gboolean, tooltip: rawptr, user: gpointer) -> gboolean {
	h := (^Canvas_Handle)(user)
	context = h.ctx
	callback_enter()
	defer callback_exit()
	if keyboard || !scope_live(h.scope) do return false
	text, r, ok := tip_at(h, f64(x), f64(y))
	if !ok do return false
	gtk_tooltip_set_text(tooltip, strings.clone_to_cstring(text, context.temp_allocator))
	area := GdkRectangle{i32(r[0]), i32(r[1]), i32(r[0] + r[2]) - i32(r[0]), i32(r[1] + r[3]) - i32(r[1])}
	gtk_tooltip_set_tip_area(tooltip, &area)
	return true
}

_canvas_tooltip :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {} // query-tooltip asks instead
_tip_bubble_show :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {}
_tip_bubble_hide :: proc() {}

_view_set_tooltip :: proc(v: View, text: string) {
	gtk_widget_set_tooltip_text((^GtkWidget)(v), strings.clone_to_cstring(text, context.temp_allocator))
}
