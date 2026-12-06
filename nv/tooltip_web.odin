#+build js
#+private
package nv

// Web tooltips: the browser's title attribute, the canvas's set to the hovered area's text
// (canvas_hover_notify from nv.js's pointermove / pointerleave), so the browser runs the delay;
// a finger's long press shows the bubble (a .nv-tip in #nv-app, nv.js's tipBubbleShow).

_canvas_tooltip :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {
	js_attr(Web_Id(uintptr(h.view)), "title", text)
}

_tip_bubble_show :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {
	fill, ink := tip_bubble_colors()
	js_tip_bubble_show(Web_Id(uintptr(h.view)), text, rect[0], rect[1], rect[2], rect[3], color_argb(fill), color_argb(ink))
}

_tip_bubble_hide :: proc() {
	js_tip_bubble_hide()
}

_view_set_tooltip :: proc(v: View, text: string) {
	js_attr(web_id(v), "title", text)
}
