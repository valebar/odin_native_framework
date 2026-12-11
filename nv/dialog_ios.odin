#+build darwin:ios
#+private
package nv

// iOS dialog backend: the card is a UIView (tertiary system background, or white with the light
// interface style for a light dialog, which its subviews inherit; rounded layer) added to the
// window, over the navigation bar too, centred at its body's size (the core's) in the safe area
// above the keyboard, the body in a UIScrollView for what does not fit; a modal dialog first adds a
// translucent black view over the whole host, with a
// UITapGestureRecognizer that reports a tap for a dismissible
// dialog (a tap on the card is the card's). A UIView takes the touches that land on it, so the
// scrim blocks the page and the bar by existing; the swipe-back gesture is turned off while a
// modal dialog is visible. The card and the scrim are retained and autoreleased before removal,
// since the close often runs from one of the card's own buttons' actions.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

@(private) dialog_scrim_target_class: NS.Class
@(private) g_dialog_scrim_target: ^NS.Object // the recognizers' target, kept for the app's life

// The window, not the navigation controller's view: iOS 26's glass bar draws above that view's
// later subviews.
@(private = "file")
dialog_host :: proc "c" () -> ^UI_View {
	return (^UI_View)(g_app.window)
}

@(private)
_dialog_show :: proc(h: ^Dialog_State) {
	host := dialog_host()
	if h.dialog.modal {
		scrim := ui_view_new()
		ui_view_set_background_color(scrim, (^UI_Color)(canvas_color(dialog_scrim(h))))
		if g_dialog_scrim_target == nil {
			cls := objc_class(&dialog_scrim_target_class, "NVDialogScrimTarget", "NSObject", {
				{"nvScrim:", auto_cast dialog_scrim_tapped, "v@:@"},
			})
			g_dialog_scrim_target = send(^NS.Object, (^NS.Object)(rawptr(cls)), "new")
		}
		tap := send(^NS.Object, objc_class_object("UITapGestureRecognizer"), "alloc")
		tap = send(^NS.Object, tap, "initWithTarget:action:", g_dialog_scrim_target, intrinsics.objc_find_selector("nvScrim:"))
		send(nil, scrim, "addGestureRecognizer:", tap)
		tap->release() // the scrim owns it
		send(nil, scrim, "setFrame:", send(NS.Rect, host, "bounds"))
		send(nil, scrim, "setAutoresizingMask:", UI_VIEW_AUTORESIZING_FLEXIBLE_SIZE)
		ui_view_add_subview(host, scrim)
		scrim->release() // the host owns it
		h.scrim = scrim
	}

	card := ui_view_new()
	if h.dialog.light {
		ui_view_set_background_color(card, (^UI_Color)(canvas_color(DIALOG_LIGHT)))
		send(nil, card, "setOverrideUserInterfaceStyle:", UI_USER_INTERFACE_STYLE_LIGHT)
	} else {
		ui_view_set_background_color(card, ui_color_tertiary_system_background())
	}
	ui_view_set_corner_radius(card, NS.Float(dialog_radius(h, 14)))
	ui_view_set_masks_to_bounds(card, true) // a small Dialog.padding leaves the body at the corners
	ui_view_add_subview(host, card) // after the scrim: above it
	card->release()
	h.card = card

	// The body scrolls when the card is shorter (a tall body, the keyboard).
	scroll := send(^UI_View, objc_class_object("UIScrollView"), "new")
	send(nil, scroll, "setContentInsetAdjustmentBehavior:", NS.Integer(2)) // Never: the card is inside the safe area
	send(nil, scroll, "setAutoresizingMask:", UI_VIEW_AUTORESIZING_FLEXIBLE_SIZE)
	ui_view_add_subview(card, scroll)
	scroll->release()
	ui_view_add_subview(scroll, (^UI_View)(h.body)) // the body keeps its own +1 until _dialog_close
	if h.dialog.modal do ui_view_end_editing(ui_view_controller_view(g_app.nav)) // the page's field gives up the keyboard
	ios_dialog_apply_modal()
}

// The card and the scrim are autoreleased, since the close often runs from one of the body's
// buttons; the body's views go with the dialog's scope.
@(private)
_dialog_close :: proc(h: ^Dialog_State) {
	for v in ([]rawptr{h.card, h.scrim}) {
		if v == nil do continue
		send(nil, (^NS.Object)(v), "retain")
		send(nil, (^NS.Object)(v), "autorelease")
		ui_view_remove_from_superview((^UI_View)(v)) // also drops the constraints that mention it
	}
	scope_retire(h.scope)
	ios_dialog_apply_modal()
}

// The core places a dialog's body: the card takes its size, centred in the host.
@(private)
dialog_body_place :: proc(v: View, r: Rect) -> bool {
	for h in g_dialogs {
		if h.body != v || h.card == nil do continue
		dialog_card_center(h, r.w, r.h)
		send(nil, (^NS.Object)(v), "setFrame:", NS.Rect{{0, 0}, {NS.Float(r.w), NS.Float(r.h)}})
		return true
	}
	return false
}

// After the host's size changed.
@(private)
dialog_cards_center :: proc() {
	for h in g_dialogs {
		if h.card == nil do continue
		size := send(NS.Rect, (^NS.Object)(h.body), "frame").size
		dialog_card_center(h, f64(size.width), f64(size.height))
	}
}

// Centred in the safe area above the keyboard, at most its height less DIALOG_EDGE above and below
// (the body scrolls in the rest), with the focused field scrolled into view.
@(private)
dialog_card_center :: proc(h: ^Dialog_State, w, height: f64) {
	host := dialog_host()
	size := send(NS.Rect, host, "bounds").size
	safe := send(UI_Edge_Insets, host, "safeAreaInsets")
	top := f64(safe.top) + DIALOG_EDGE
	bottom := f64(size.height) - f64(safe.bottom) - g_keyboard_inset - DIALOG_EDGE
	card_h := max(min(height, bottom - top), 0)
	r := NS.Rect{{NS.Float((f64(size.width) - w) / 2), NS.Float(top + (bottom - top - card_h) / 2)}, {NS.Float(w), NS.Float(card_h)}}
	send(nil, (^NS.Object)(h.card), "setFrame:", ios_pixel_rect(r))
	scroll := send(^NS.Object, (^NS.Object)(h.body), "superview")
	send(nil, scroll, "setFrame:", NS.Rect{{0, 0}, {NS.Float(w), NS.Float(card_h)}})
	send(nil, scroll, "setContentSize:", NS.Size{NS.Float(w), NS.Float(height)})
	if f := dialog_first_responder((^NS.Object)(h.body)); f != nil {
		send(nil, scroll, "scrollRectToVisible:animated:", send(NS.Rect, scroll, "convertRect:fromView:", send(NS.Rect, f, "bounds"), f), NS.BOOL(false))
	}
}

@(private = "file")
dialog_first_responder :: proc(v: ^NS.Object) -> ^NS.Object {
	if send(NS.BOOL, v, "isFirstResponder") do return v
	subviews := send(^NS.Array, v, "subviews")
	for i in 0 ..< subviews->count() {
		if f := dialog_first_responder(subviews->objectAs(i, ^NS.Object)); f != nil do return f
	}
	return nil
}

@(private)
dialog_scrim_tapped :: proc "c" (_: NS.id, _: NS.SEL, tap: NS.id) {
	dialog_scrim_notify(rawptr(send(^NS.Object, (^NS.Object)(tap), "view")))
}

// The navigation controller may raise its bar above later subviews during a transition, so a
// dialog coming back is brought to the front again.
@(private)
_dialog_set_hidden :: proc(h: ^Dialog_State, hidden: bool) {
	host := dialog_host()
	for v in ([]rawptr{h.scrim, h.card}) {
		if v == nil do continue
		ui_view_set_hidden((^UI_View)(v), NS.BOOL(hidden))
		if !hidden {
			ui_view_bring_to_front(host, (^UI_View)(v))
			canvas_wake_hidden((^NS.Object)(v))
		}
	}
	ios_dialog_apply_modal()
}

// The swipe-back gesture follows the top page's modal state.
@(private)
ios_dialog_apply_modal :: proc() {
	ui_gesture_recognizer_set_enabled(ui_navigation_controller_pop_gesture(g_app.nav), NS.BOOL(dialog_top_modal() == nil))
}
