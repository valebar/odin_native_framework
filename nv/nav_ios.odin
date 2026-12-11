#+build darwin:ios
#+private
package nv

// iOS navigation backend: every page is an NVPageController (a UIViewController) pushed on the
// UINavigationController from app_ios.odin, which provides the navigation bar, the back button and
// the swipe gesture. The page's actions are the controller's right bar button items. The
// controller's didMoveToParentViewController: keeps the Odin stack in sync with pops the user made
// and says when a popped page's tree is really gone. A pushed page's back button goes through
// nav_back_notify (its backAction), so the back handler is asked; the swipe asks it as it begins and
// is cancelled when the app took it. The navigation bar follows the shown page's bar_hidden.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private) page_controller_class: NS.Class

// A page pop() removed, until its controller leaves the navigation controller.
@(private) Retiring :: struct {
	vc:    NS.id, // retained
	scope: ^Scope,
}

// Returns an owned (+1) controller showing the page's view in a holder that page_did_layout frames
// to the safe area, which ends above the bar and the keyboard (app_ios.odin).
@(private)
page_controller_new :: proc(e: ^Page_State) -> ^UI_View_Controller {
	cls := objc_class(&page_controller_class, "NVPageController", "UIViewController", {
		{"didMoveToParentViewController:", auto_cast page_did_move, "v@:@"},
		{"viewDidLayoutSubviews", auto_cast page_did_layout, "v@:"},
	})
	container := ui_view_new()
	ui_view_set_background_color(container, ui_color_system_background())
	holder := holder_view_new()
	ui_view_add_subview(container, holder)
	holder->release()
	ui_view_add_subview(holder, (^UI_View)(e.root)) // retains it; the root's +1 belongs to the page's scope
	vc := send(^UI_View_Controller, (^UI_View_Controller)(OBJC.class_createInstance(cls, 0)), "init")
	ui_view_controller_set_view(vc, container)
	container->release()
	ui_view_controller_set_title(vc, ns_string(e.page.title))
	ios_apply_actions(vc, e)
	ios_apply_leading(vc, e)
	e.native = vc // owned by the navigation controller
	return vc
}

// The left items: the menu button on a root page with a drawer (Flutter's hamburger where a back
// button would be), then the page's bar_leading in a wrapper of its natural size. Pushed pages keep
// their back button (leftItemsSupplementBackButton). The old array is autoreleased like the actions'.
@(private)
ios_apply_leading :: proc(vc: ^UI_View_Controller, e: ^Page_State) {
	nav_item := ui_view_controller_navigation_item(vc)
	if old := send(^NS.Object, nav_item, "leftBarButtonItems"); old != nil {
		send(nil, old, "retain")
		send(nil, old, "autorelease")
	}
	items: [2]^NS.Object
	n := 0
	if nav_shows_menu(e) {
		item := ui_bar_button_item_with_image(ui_image_system(ns_string(sf_symbol_names[.Menu])), g_app.nav_target, intrinsics.objc_find_selector("nvMenu:"))
		ui_bar_button_item_set_accessibility_label(item, ns_string("Menu"))
		items[n] = item
		n += 1
	}
	if e.bar_leading != nil {
		items[n] = ios_custom_item((^UI_View)(e.bar_leading))
		n += 1
	}
	array := array_with_objects(raw_data(items[:]), n) // retains the items
	for item in items[:n] do send(nil, item, "release")
	send(nil, nav_item, "setLeftItemsSupplementBackButton:", NS.BOOL(true))
	send(nil, nav_item, "setLeftBarButtonItems:", array)
}

// An owned (+1) bar item showing `view` (a page's bar_leading or bar_trailing) in a wrapper of its
// natural size, at most the bar's height; the bar sizes the item from the wrapper's frame.
@(private)
ios_custom_item :: proc(view: ^UI_View) -> ^NS.Object {
	size := bar_view_size(node_natural(node_of(View(view))))
	frame := NS.Rect{{0, 0}, {NS.Float(size.x), NS.Float(size.y)}}
	wrapper := ui_view_new()
	send(nil, wrapper, "setFrame:", frame)
	ui_view_add_subview(wrapper, view)
	send(nil, view, "setFrame:", frame)
	alloc := send(^NS.Object, objc_class_object("UIBarButtonItem"), "alloc")
	item := send(^NS.Object, alloc, "initWithCustomView:", wrapper)
	wrapper->release()
	if send(bool, item, "respondsToSelector:", intrinsics.objc_find_selector("setHidesSharedBackground:")) {
		send(nil, item, "setHidesSharedBackground:", NS.BOOL(true)) // iOS 26: no glass capsule around it
	}
	return item
}

// viewDidLayoutSubviews: the holder takes the safe area and the page its size.
@(private)
page_did_layout :: proc "c" (self: NS.id, cmd: NS.SEL) {
	objc_send_super(self, page_controller_class, cmd)
	context = g_app.ctx
	view := send(^NS.Object, (^NS.Object)(self), "view")
	frame := ios_pixel_rect(send(NS.Rect, send(^NS.Object, view, "safeAreaLayoutGuide"), "layoutFrame"))
	holder := send(^NS.Object, send(^NS.Array, view, "subviews"), "firstObject")
	send(nil, holder, "setFrame:", frame)
	w, h := f64(frame.size.width), f64(frame.size.height)
	for e, i in g_nav do if e.native == rawptr(self) {
		// UIKit lays out a covered page's view only while it shows (a swipe back reveals it).
		if i == len(g_nav) - 1 do nav_layout_notify(e, w, h)
		else do nav_layout_shown(e, w, h)
		return
	}
}

// A bar view's size: at most the bar's height (the core places it so).
@(private)
bar_view_size :: proc(size: [2]f64) -> [2]f64 {
	return {size.x, min(size.y, g_backend.bar_view_height)}
}

// The core places the top page's bar view at its natural size: its item is made again for a new one.
@(private)
nav_bar_view_place :: proc(v: View, r: Rect) -> bool {
	if len(g_nav) == 0 do return false
	e := g_nav[len(g_nav) - 1]
	if v != e.bar_leading && v != e.bar_trailing do return false
	size := bar_view_size({r.w, r.h})
	view := (^NS.Object)(v)
	if wrapper := send(^NS.Object, view, "superview"); wrapper != nil {
		have := send(NS.Rect, wrapper, "frame").size
		if f64(have.width) == size.x && f64(have.height) == size.y do return true // already that size (just made)
	}
	if vc := (^UI_View_Controller)(e.native); vc != nil {
		if v == e.bar_leading do ios_apply_leading(vc, e)
		else do ios_apply_actions(vc, e)
	}
	return true
}

// Every page has its own controller, so a lower page can be updated too.
@(private)
_nav_chrome_changed :: proc(e: ^Page_State, parts: Chrome_Parts) {
	vc := (^UI_View_Controller)(e.native)
	if vc == nil do return
	if .Title in parts do ui_view_controller_set_title(vc, ns_string(e.page.title))
	if parts & {.Leading, .Menu} != {} do ios_apply_leading(vc, e)
	if parts & {.Actions, .Trailing} != {} do ios_apply_actions(vc, e) // the trailing view is the last right item
	if .Bar_Hidden in parts && g_app.nav != nil && send(rawptr, g_app.nav, "topViewController") == e.native {
		ios_bar_apply(NS.id(e.native), false)
	}
}

// rightBarButtonItems lays out from the right, so the declared order goes in reversed, then the
// page's bar_trailing. The old items may be inside their own action right now, so their array is
// autoreleased before it is replaced.
@(private)
ios_apply_actions :: proc(vc: ^UI_View_Controller, e: ^Page_State) {
	nav_item := ui_view_controller_navigation_item(vc)
	if old := ui_navigation_item_right_items(nav_item); old != nil {
		send(nil, old, "retain")
		send(nil, old, "autorelease")
	}
	trailing := e.bar_trailing != nil ? 1 : 0
	items := make([]^NS.Object, len(e.actions) + trailing, context.temp_allocator)
	if trailing == 1 do items[len(items) - 1] = ios_custom_item((^UI_View)(e.bar_trailing)) // left of the actions
	for h, i in e.actions {
		action := intrinsics.objc_find_selector("nvAction:")
		title := ns_string(h.action.title)
		item: ^UI_Bar_Button_Item
		if image := apple_icon_image(h.action.icon, nil, 22); image != nil {
			item = ui_bar_button_item_with_image((^UI_Image)(image), g_app.nav_target, action)
			ui_bar_button_item_set_accessibility_label(item, title)
		} else {
			item = ui_bar_button_item_with_title(title, g_app.nav_target, action)
		}
		object_set_tag(item, NS.Integer(uintptr(h)))
		items[len(e.actions) - 1 - i] = item
	}
	array := array_with_objects(raw_data(items), len(items)) // retains the items
	for item in items do send(nil, item, "release")
	ui_navigation_item_set_right_items(nav_item, array)
}

@(private)
_nav_push :: proc(e: ^Page_State) {
	vc := page_controller_new(e)
	if g_app.back_action != nil do send(nil, ui_view_controller_navigation_item(vc), "setBackAction:", g_app.back_action)
	ui_navigation_controller_push(g_app.nav, vc, true)
	vc->release()
}

// UIKit refuses a pop while another transition is still animating and returns nil, or queues it
// behind that transition; page_did_move covers the queued case. Mid-swipe it ends the swipe inside
// the call, the controller's didMove included, so _nav_release retires that page at once.
@(private)
_nav_pop :: proc(top, below: ^Page_State) -> bool {
	g_app.popping = top
	ok := ui_navigation_controller_pop(g_app.nav, true) != nil
	g_app.popping = nil
	if !ok do g_app.popped_gone = nil
	return ok
}

// A page popped by pop() is still on screen through the pop animation (drawRect:, table cells and
// touches can still reach its handles), and a transition queued behind the pop lays it out once
// more, so its scope waits for the controller's didMoveToParentViewController:nil. A back button
// or swipe gets here from inside that call, and a pop that ended a swipe after it (popped_gone),
// with the tree already gone.
@(private)
_nav_release :: proc(e: ^Page_State) {
	if e == g_app.removing || e == g_app.popped_gone {
		g_app.popped_gone = nil
		scope_retire(e.scope)
		return
	}
	vc := (^NS.Object)(e.native)
	send(nil, vc, "retain") // keeps the pointer unique until page_did_move matches it
	append(&g_app.retiring, Retiring{NS.id(vc), e.scope})
}

// didMoveToParentViewController:. UIKit sends nil once a popped controller has left the navigation
// controller, after its transition, whoever popped it. Unlike the delegate's didShow, it names the
// page, so a push queued behind the pop is left alone. A controller that still has a parent was not
// removed (a cancelled swipe keeps it), so nothing is done for it. UIViewController's own
// implementation does nothing, so no super call.
@(private)
page_did_move :: proc "c" (self: NS.id, _: NS.SEL, parent: NS.id) {
	if parent != nil || send(^NS.Object, (^NS.Object)(self), "parentViewController") != nil do return
	context = g_app.ctx
	if g_app.popping != nil && g_app.popping.native == rawptr(self) { // inside _nav_pop
		g_app.popped_gone = g_app.popping
		return
	}
	callback_enter()
	defer callback_exit()
	for r, i in g_app.retiring do if r.vc == self { // pop(): the bookkeeping ran, only the scope waited
		ordered_remove(&g_app.retiring, i)
		scope_retire(r.scope)
		send(nil, (^NS.Object)(self), "autorelease")
		return
	}
	for e in g_nav[1:] do if e.native == rawptr(self) { // the back button or a swipe
		g_app.removing = e
		nav_system_pop_page(e)
		g_app.removing = nil
		return
	}
}

// UINavigationControllerDelegate: a push or pop finished (animated or not), so a pop UIKit
// refused meanwhile goes now (nav_transition_done; ios_bar_sync for a cancelled one).
@(private)
nav_did_show :: proc "c" (self: NS.id, _: NS.SEL, nav: NS.id, vc: NS.id, animated: NS.BOOL) {
	context = g_app.ctx
	ios_bar_apply(vc, false) // a cancelled swipe showed the page below in willShow
	nav_transition_done()
}

// willShow: the bar as the page coming up wants it, with the transition; at its end (a cancelled
// swipe stays on the top page, without a didShow) the top page's again.
@(private)
nav_will_show :: proc "c" (self: NS.id, _: NS.SEL, nav: NS.id, vc: NS.id, animated: NS.BOOL) {
	context = g_app.ctx
	ios_bar_apply(vc, bool(animated))
	if tc := send(^NS.Object, g_app.nav, "transitionCoordinator"); tc != nil {
		if g_app.bar_sync == nil do g_app.bar_sync = NS.Block_createGlobalWithParam(nil, ios_bar_sync, nv_heap())
		send(NS.BOOL, tc, "animateAlongsideTransition:completion:", NS.id(nil), g_app.bar_sync)
	}
}

// The transition's completion. A cancelled swipe may send no didShow (iOS 27.1 sends one), so a pop
// refused meanwhile, and a pop_to_root waiting on it, also go from here once UIKit left the transition.
@(private)
ios_bar_sync :: proc "c" (_: rawptr, tc: NS.id) {
	context = g_app.ctx
	ios_bar_apply(send(NS.id, g_app.nav, "topViewController"), false)
	if tc != nil && bool(send(NS.BOOL, (^NS.Object)(tc), "isCancelled")) {
		post_main(proc(_: rawptr) {nav_transition_done()}, nil)
	}
}

@(private)
ios_bar_apply :: proc(vc: NS.id, animated: bool) {
	for e in g_nav do if e.native == rawptr(vc) {
		if bool(send(NS.BOOL, g_app.nav, "isNavigationBarHidden")) != e.bar_hidden {
			send(nil, g_app.nav, "setNavigationBarHidden:animated:", NS.BOOL(e.bar_hidden), NS.BOOL(animated))
		}
		return
	}
}

// The pushed pages' backAction and a target on the swipe-back recognizers (iOS 26's content swipe
// too), once the navigation controller exists.
@(private)
ios_back_install :: proc() {
	block := NS.Block_createGlobalWithParam(nil, ios_back_tapped, nv_heap())
	g_app.back_action = send(^NS.Object, objc_class_object("UIAction"), "actionWithHandler:", block)
	send(nil, g_app.back_action, "retain") // for the run
	swipe := intrinsics.objc_find_selector("nvSwipeBack:")
	send(nil, ui_navigation_controller_pop_gesture(g_app.nav), "addTarget:action:", g_app.nav_target, swipe)
	if send(NS.BOOL, g_app.nav, "respondsToSelector:", intrinsics.objc_find_selector("interactiveContentPopGestureRecognizer")) {
		if g := send(^NS.Object, g_app.nav, "interactiveContentPopGestureRecognizer"); g != nil do send(nil, g, "addTarget:action:", g_app.nav_target, swipe)
	}
}

@(private)
ios_back_tapped :: proc "c" (_: rawptr, _: NS.id) {
	context = g_app.ctx
	nav_back_notify()
}

// A swipe back began (state 1): a modal dialog (iOS 26's content swipe stays on under one), an open
// drawer or the back handler cancels it (enabled off and on).
@(private)
nav_swipe_back :: proc "c" (self: NS.id, _: NS.SEL, rec: NS.id) {
	context = g_app.ctx
	g := (^NS.Object)(rec)
	if send(NS.Integer, g, "state") != 1 do return
	callback_enter()
	defer callback_exit()
	if dialog_top_modal() == nil {
		if s := scaffold_top_drawer(); s != nil {
			scaffold_close_drawer(handle_of(s))
		} else if !back_handled() {
			return
		}
	}
	send(nil, g, "setEnabled:", NS.BOOL(false))
	send(nil, g, "setEnabled:", NS.BOOL(true))
}

// The menu button; the scrim of a modal dialog covers the bar, so it needs no check of its own.
@(private)
nav_menu_clicked :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_app.ctx
	nav_menu_notify()
}
