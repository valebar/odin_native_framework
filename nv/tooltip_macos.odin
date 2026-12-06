#+build darwin:default
#+private
package nv

// macOS tooltips: AppKit's own. A canvas installs a tooltip rect per area (addToolTipRect:, the
// view as the owner, the area's index + 1 as user data) whenever a draw changed them, so AppKit
// shows, moves and hides them on hover; a rect added under a resting mouse waits for it to move
// out and back in; one a later barrier covers whole is left out. No hover tracking of nv's
// (canvas_hover_notify) and no bubble (no touch).

import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"

canvas_tooltips_install :: proc(h: ^Canvas_Handle) {
	view := (^NS.Object)(h.view)
	send(nil, view, "removeAllToolTips")
	t := h.tips
	items: for it, i in t.items {
		if it.text[1] == 0 do continue // a barrier or a cursor's only
		for b in t.items[i + 1:] do if b.barrier && auto_covers(b.rect, it.rect) do continue items
		r := NS.Rect{{NS.Float(it.rect[0]), NS.Float(it.rect[1])}, {NS.Float(it.rect[2]), NS.Float(it.rect[3])}}
		send(NS.Integer, view, "addToolTipRect:owner:userData:", r, view, rawptr(uintptr(i + 1)))
	}
}

// NSViewToolTipOwner: the area's text as the draw that installed it recorded it.
canvas_tooltip_string :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id, _: NS.Integer, _: NS.Point, data: rawptr) -> ^NS.String {
	h := objc_handle(self, Canvas_Handle)
	context = h.ctx
	return ns_string(tip_item_text(h, int(uintptr(data)) - 1))
}

_canvas_tooltip :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {} // AppKit tracks the areas itself
_tip_bubble_show :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {}
_tip_bubble_hide :: proc() {}

_view_set_tooltip :: proc(v: View, text: string) {
	view_set_tool_tip((^AK.View)(v), ns_string(text))
}
