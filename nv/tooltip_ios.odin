#+build darwin:ios
#+private
package nv

// iOS tooltips: no hover, so a canvas area's tooltip is the long press's bubble (tooltip.odin): a
// rounded UIView holding a UILabel, added to the window over everything and ignoring touches. A
// view's own tooltip is a UIToolTipInteraction (iOS 15: a pointer's hover on iPad), not a press.

import NS "core:sys/darwin/Foundation"

g_tip_bubble: ^NS.Object // owned; nil when none shows

_canvas_tooltip :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {}

_tip_bubble_show :: proc(h: ^Canvas_Handle, text: string, rect: [4]f64) {
	_tip_bubble_hide()
	window := (^NS.Object)(g_app.window)
	if window == nil do return
	bounds := send(NS.Rect, window, "bounds")
	win := [2]f64{f64(bounds.size.width), f64(bounds.size.height)}
	centre := send(NS.Point, (^NS.Object)(h.view), "convertPoint:toView:", NS.Point{NS.Float(rect[0] + rect[2] / 2), NS.Float(rect[1] + rect[3] / 2)}, NS.id(nil))

	fill, ink := tip_bubble_colors()
	label := (^NS.Object)(ui_label_new())
	ui_label_set_text((^UI_Label)(label), ns_string(text))
	ui_label_set_font((^UI_Label)(label), ui_font_system(TIP_FONT_SIZE))
	send(nil, label, "setTextColor:", canvas_color(ink))
	send(nil, label, "setNumberOfLines:", NS.Integer(0))
	size := send(NS.Size, label, "sizeThatFits:", NS.Size{NS.Float(tip_text_max_width(win.x)), 10000})
	box := tip_bubble_box({f64(centre.x), f64(centre.y)}, tip_bubble_size({f64(size.width), f64(size.height)}), win)

	bubble := send(^NS.Object, objc_class_object("UIView"), "new")
	send(nil, bubble, "setFrame:", NS.Rect{{NS.Float(box[0]), NS.Float(box[1])}, {NS.Float(box[2]), NS.Float(box[3])}})
	send(nil, bubble, "setBackgroundColor:", canvas_color(fill))
	send(nil, send(^NS.Object, bubble, "layer"), "setCornerRadius:", NS.Float(TIP_RADIUS))
	send(nil, bubble, "setUserInteractionEnabled:", NS.BOOL(false))
	send(nil, label, "setFrame:", NS.Rect{{TIP_PAD_H, NS.Float((box[3] - f64(size.height)) / 2)}, size})
	send(nil, bubble, "addSubview:", label)
	send(nil, label, "release")
	send(nil, window, "addSubview:", bubble)
	g_tip_bubble = bubble
}

_tip_bubble_hide :: proc() {
	if g_tip_bubble == nil do return
	send(nil, g_tip_bubble, "removeFromSuperview")
	send(nil, g_tip_bubble, "release")
	g_tip_bubble = nil
}

_view_set_tooltip :: proc(v: View, text: string) {
	cls := objc_class_object("UIToolTipInteraction")
	if cls == nil do return
	it := send(^NS.Object, send(^NS.Object, cls, "alloc"), "initWithDefaultToolTip:", ns_string(text))
	send(nil, (^NS.Object)(v), "addInteraction:", it)
	send(nil, it, "release")
}
