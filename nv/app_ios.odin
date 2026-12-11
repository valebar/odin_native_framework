#+build darwin:ios
#+private
package nv

// iOS app backend: UIApplicationMain + scene lifecycle (NVSceneDelegate is named in ios/Info.plist).
// The window's root is a UINavigationController whose root view controller wraps the root page
// (nav_ios.odin).

import "base:intrinsics"
import "base:runtime"
import "core:c/libc"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private) app_delegate_class, scene_delegate_class, nav_target_class, nav_controller_class: NS.Class

@(private) g_app: struct {
	ctx:          runtime.Context,
	window:       ^UI_Window,
	nav:          ^UI_Navigation_Controller, // owned by the window
	nav_target:   NS.id,                     // NVNavTarget: receives the bar button items' actions and the keyboard's frame
	removing:     ^Page_State,              // the page whose controller is inside didMoveToParentViewController:nil
	retiring:     [dynamic]Retiring,         // pages pop() removed, until their controllers leave (nav_ios.odin)
	popping:      ^Page_State,              // the page inside _nav_pop's popViewController
	popped_gone:  ^Page_State,              // its controller left inside that call (UIKit ended a swipe)
	back_action:  ^NS.Object,                // the pushed pages' backAction (UIAction): nav_back_notify
	bar_sync:     ^NS.Block,                 // a transition's completion: the bar as the top page wants it
}

@(private)
_run :: proc() {
	g_app.ctx = context

	// UIKit instantiates the app and scene delegates itself (the scene delegate by the name in
	// ios/Info.plist); the nav target is a singleton with no ivars.
	objc_class(&app_delegate_class, "NVAppDelegate", "UIResponder", {
		{"application:didFinishLaunchingWithOptions:", auto_cast did_finish_launching, "B@:@@"},
		{"applicationWillTerminate:", auto_cast will_terminate, "v@:@"},
	}, {"UIApplicationDelegate"})
	objc_class(&scene_delegate_class, "NVSceneDelegate", "UIResponder", {
		{"scene:willConnectToSession:options:", auto_cast scene_will_connect, "v@:@@@"},
		{"window", auto_cast scene_window, "@@:"},
		{"sceneDidBecomeActive:", auto_cast scene_did_become_active, "v@:@"},
		{"sceneWillResignActive:", auto_cast scene_will_resign_active, "v@:@"},
		{"sceneWillEnterForeground:", auto_cast scene_will_enter_foreground, "v@:@"},
		{"sceneDidEnterBackground:", auto_cast scene_did_enter_background, "v@:@"},
	}, {"UIWindowSceneDelegate"})
	nav_target := objc_class(&nav_target_class, "NVNavTarget", "NSObject", {
		{"nvAction:", auto_cast nav_action_clicked, "v@:@"},
		{"nvMenu:", auto_cast nav_menu_clicked, "v@:@"},
		{"nvKeyboard:", auto_cast keyboard_frame_changed, "v@:@"},
		{"navigationController:didShowViewController:animated:", auto_cast nav_did_show, "v@:@@B"},
		{"navigationController:willShowViewController:animated:", auto_cast nav_will_show, "v@:@@B"},
		{"nvSwipeBack:", auto_cast nav_swipe_back, "v@:@"},
	}, {"UINavigationControllerDelegate"})
	g_app.nav_target = OBJC.class_createInstance(nav_target, 0)

	args := runtime.args__.([]cstring) // UTF-8 everywhere but Windows
	UIApplicationMain(i32(len(args)), raw_data(args), nil, NS.AT("NVAppDelegate"))
}

@(private)
did_finish_launching :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id, _: NS.id) -> NS.BOOL {
	return true
}

// Rare on iOS (a suspended app is killed without it), but the one notice there is.
@(private)
will_terminate :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_app.ctx
	quit_notify()
}

// The scene's lifecycle, as Flutter maps it: active is Resumed, resigning and entering the
// foreground are Inactive, the background is Paused.
@(private)
scene_did_become_active :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_app.ctx
	lifecycle_notify(.Resumed)
}

@(private)
scene_will_resign_active :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_app.ctx
	lifecycle_notify(.Inactive)
}

@(private)
scene_will_enter_foreground :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_app.ctx
	lifecycle_notify(.Inactive)
}

@(private)
scene_did_enter_background :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_app.ctx
	lifecycle_notify(.Paused)
}

@(private)
scene_window :: proc "c" (self: NS.id, _: NS.SEL) -> ^UI_Window {
	return g_app.window
}

@(private)
scene_will_connect :: proc "c" (self: NS.id, _: NS.SEL, scene: NS.id, _: NS.id, _: NS.id) {
	context = g_app.ctx
	callback_enter()
	defer callback_exit()
	theme_start()

	// The navigation controller wants its root view controller up front, so the root page
	// doesn't go through _nav_push.
	nav_build(g_nav[0])
	root := page_controller_new(g_nav[0])
	// NVNavController: the status bar and the home indicator follow g_immersive; a new size
	// centres the dialog cards again.
	nav_cls := objc_class(&nav_controller_class, "NVNavController", "UINavigationController", {
		{"prefersStatusBarHidden", auto_cast nav_prefers_immersive, "B@:"},
		{"prefersHomeIndicatorAutoHidden", auto_cast nav_prefers_immersive, "B@:"},
		{"childViewControllerForStatusBarHidden", auto_cast nav_no_child, "@@:"},
		{"childViewControllerForHomeIndicatorAutoHidden", auto_cast nav_no_child, "@@:"},
		{"viewDidLayoutSubviews", auto_cast nav_did_layout, "v@:"},
	})
	nav := send(^UI_Navigation_Controller, (^UI_Navigation_Controller)(OBJC.class_createInstance(nav_cls, 0)), "initWithRootViewController:", root)
	root->release()
	g_app.nav = nav
	send(nil, nav, "setDelegate:", g_app.nav_target) // nav_did_show: when transitions end
	send(nil, nav, "setNavigationBarHidden:animated:", NS.BOOL(g_nav[0].bar_hidden), NS.BOOL(false))
	ios_back_install()

	g_app.window = ui_window_new(scene)
	theme_install(g_app.window)
	ui_window_set_root_view_controller(g_app.window, nav)
	nav->release()
	ui_window_make_key_and_visible(g_app.window)
	nav_flush_pending() // pages the root build pushed

	center := send(^NS.Object, NS.NotificationCenter, "defaultCenter")
	send(nil, center, "addObserver:selector:name:object:", g_app.nav_target, intrinsics.objc_find_selector("nvKeyboard:"),
		NS.AT("UIKeyboardWillChangeFrameNotification"), NS.id(nil))
}

// What the keyboard covers below the system's safe area becomes the navigation controller's
// additional bottom inset, so the pages (framed to the safe area) end above it, as Flutter's
// Scaffold resizes. Hiding sends an end frame below the screen: no overlap.
@(private)
keyboard_frame_changed :: proc "c" (self: NS.id, _: NS.SEL, note: ^NS.Object) {
	view := ui_view_controller_view(g_app.nav)
	window := send(^NS.Object, view, "window")
	if window == nil do return
	value := send(^NS.Object, send(^NS.Object, note, "userInfo"), "objectForKey:", NS.AT("UIKeyboardFrameEndUserInfoKey"))
	space := send(^NS.Object, send(^NS.Object, window, "screen"), "coordinateSpace")
	frame := send(NS.Rect, view, "convertRect:fromCoordinateSpace:", send(NS.Rect, value, "CGRectValue"), space)
	bounds := send(NS.Rect, view, "bounds")
	insets := send(UI_Edge_Insets, g_app.nav, "additionalSafeAreaInsets")
	system := send(UI_Edge_Insets, view, "safeAreaInsets").bottom - insets.bottom
	insets.bottom = max(0, bounds.origin.y + bounds.size.height - frame.origin.y - system)
	// A floating or split iPad keyboard ends above the bottom: it covers no strip there.
	if frame.origin.y + frame.size.height < bounds.origin.y + bounds.size.height - 1 do insets.bottom = 0
	keyboard_notify(f64(insets.bottom))
	send(nil, g_app.nav, "setAdditionalSafeAreaInsets:", insets)
}

@(private)
nav_did_layout :: proc "c" (self: NS.id, cmd: NS.SEL) {
	objc_send_super(self, nav_controller_class, cmd)
	context = g_app.ctx
	dialog_cards_center()
}

@(private)
nav_prefers_immersive :: proc "c" (self: NS.id, _: NS.SEL) -> NS.BOOL {
	return NS.BOOL(g_immersive)
}

@(private)
nav_no_child :: proc "c" (self: NS.id, _: NS.SEL) -> NS.id {
	return nil
}

@(private)
_immersive_changed :: proc() {
	if g_app.nav == nil do return // NVNavController reads it when it shows
	send(nil, g_app.nav, "setNeedsStatusBarAppearanceUpdate")
	send(nil, g_app.nav, "setNeedsUpdateOfHomeIndicatorAutoHidden")
}

// UIKit has no quit: the handler, then the process ends.
@(private)
_quit :: proc() {
	quit_notify()
	libc.exit(0)
}
