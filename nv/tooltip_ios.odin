#+build darwin:ios
#+private
package nv

// iOS tooltips: no hover, so a canvas area's tooltip is the long press's bubble (tooltip.odin): a
// rounded UIView holding a UILabel, added to the window over everything and ignoring touches. A
// view's own tooltip is a UIToolTipInteraction (a pointer's hover on iPad), which also holds its
// text, and a UILongPressGestureRecognizer that shows the same bubble (tip_view_press); recognized,
// it cancels the view's touch, so the button or tap row under it does not fire. A view that takes
// no touches (a label) gets no long press.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

g_tip_bubble: ^NS.Object // owned; nil when none shows

@(private = "file") tip_press_class: NS.Class
@(private = "file") g_tip_press_target: ^NS.Object // the recognizers' target, kept for the app's life

_canvas_tooltip :: proc(h: ^Canvas_State, text: string, rect: [4]f64) {}

_tip_bubble :: proc(h: ^Canvas_State, text: string, rect: [4]f64) {
	tip_bubble_show(h != nil ? (^NS.Object)(h.view) : nil, text, rect)
}

// The bubble for `rect` of `view` (its points); nil: none.
@(private = "file")
tip_bubble_show :: proc(view: ^NS.Object, text: string, rect: [4]f64) {
	if g_tip_bubble != nil {
		send(nil, g_tip_bubble, "removeFromSuperview")
		send(nil, g_tip_bubble, "release")
		g_tip_bubble = nil
	}
	if view == nil do return
	window := (^NS.Object)(g_app.window)
	if window == nil do return
	bounds := send(NS.Rect, window, "bounds")
	win := [2]f64{f64(bounds.size.width), f64(bounds.size.height)}
	centre := send(NS.Point, view, "convertPoint:toView:", NS.Point{NS.Float(rect[0] + rect[2] / 2), NS.Float(rect[1] + rect[3] / 2)}, NS.id(nil))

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

// A later call for the same view changes the text.
_view_set_tooltip :: proc(v: View, text: string) {
	view := (^NS.Object)(v)
	if it := view_tip_interaction(view); it != nil {
		send(nil, it, "setDefaultToolTip:", ns_string(text))
		return
	}
	it := send(^NS.Object, send(^NS.Object, objc_class_object("UIToolTipInteraction"), "alloc"), "initWithDefaultToolTip:", ns_string(text))
	send(nil, view, "addInteraction:", it)
	send(nil, it, "release")

	if g_tip_press_target == nil {
		cls := objc_class(&tip_press_class, "NVTipPressTarget", "NSObject", {{"nvTipPress:", auto_cast tip_press, "v@:@"}})
		g_tip_press_target = send(^NS.Object, (^NS.Object)(rawptr(cls)), "new")
	}
	lp := send(^NS.Object, objc_class_object("UILongPressGestureRecognizer"), "alloc")
	lp = send(^NS.Object, lp, "initWithTarget:action:", g_tip_press_target, intrinsics.objc_find_selector("nvTipPress:"))
	send(nil, lp, "setMinimumPressDuration:", NS.TimeInterval(f64(TIP_LONG_PRESS_MS) / 1000))
	send(nil, lp, "setAllowableMovement:", NS.Float(TIP_SLOP))
	send(nil, view, "addGestureRecognizer:", lp)
	send(nil, lp, "release") // the view owns it
}

@(private = "file")
view_tip_interaction :: proc(view: ^NS.Object) -> ^NS.Object {
	cls := objc_class_object("UIToolTipInteraction")
	list := send(^NS.Object, view, "interactions")
	for i in 0 ..< send(NS.UInteger, list, "count") {
		it := send(^NS.Object, list, "objectAtIndex:", i)
		if send(NS.BOOL, it, "isKindOfClass:", cls) do return it
	}
	return nil
}

// UIGestureRecognizerState: Began 1, Ended 3, Cancelled 4.
@(private = "file")
tip_press :: proc "c" (_: NS.id, _: NS.SEL, recognizer: NS.id) {
	context = g_app.ctx
	callback_enter()
	defer callback_exit()
	view := send(^NS.Object, (^NS.Object)(recognizer), "view")
	switch send(NS.Integer, (^NS.Object)(recognizer), "state") {
	case 1:
		it := view_tip_interaction(view)
		if it == nil do return
		tip := send(^NS.Object, it, "defaultToolTip")
		if tip == nil do return
		text := string(send(cstring, tip, "UTF8String"))
		if text == "" do return
		tip_view_press(View(view), true)
		b := send(NS.Rect, view, "bounds")
		tip_bubble_show(view, text, {0, 0, f64(b.size.width), f64(b.size.height)})
	case 3, 4:
		tip_view_press(View(view), false)
	}
}
