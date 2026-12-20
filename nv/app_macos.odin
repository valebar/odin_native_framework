#+build darwin:default
#+private
package nv

// macOS app backend: one NSWindow whose content view is a container holding the pages
// (nav_macos.odin) and the dialogs (dialog_macos.odin), and whose title bar carries the back
// button and the page's action buttons.

import "base:intrinsics"
import "base:runtime"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"
import AK "vendor:darwin/AppKit"

@(private) nav_target_class: NS.Class // NVNavTarget, the back button's and the actions' target

@(private) g_macos: struct {
	ctx:    runtime.Context,
	window: ^AK.Window,
	content: ^AK.View, // the window's content view: pages and dialogs are its subviews
	back:   ^Titlebar_Accessory_View_Controller, // owned for the run; detached on the root page
	back_attached: bool,
	menu:   ^Titlebar_Accessory_View_Controller, // owned for the run; attached on a root page with a drawer (nav_shows_menu)
	menu_attached: bool,
	actions: ^Titlebar_Accessory_View_Controller, // trailing; the top page's action buttons, nil when it has none
	leading: ^Titlebar_Accessory_View_Controller, // the top page's bar_leading after back / menu, nil when it has none
	nav_target: NS.id, // NVNavTarget: receives the back button's and the actions' clicks
}

@(private)
_run :: proc() {
	g_macos.ctx = context
	app := AK.Application.sharedApplication()
	app->setActivationPolicy(.Regular)
	delegate := AK.application_delegate_register_and_alloc({
		applicationShouldTerminateAfterLastWindowClosed = proc(_: ^AK.Application) -> bool { return true },
		applicationWillTerminate = proc(_: ^NS.Notification) { quit_notify() },
		applicationOpenURLs = macos_open_urls,
	}, "NVAppDelegate", context)
	app->setDelegate(delegate)
	macos_main_menu_install(app)
	theme_start()

	// The size asked for (window_set_size), within the screen's visible area less the title bar.
	w, h := window_initial_size()
	if screen := send(^NS.Object, objc_class_object("NSScreen"), "mainScreen"); screen != nil {
		visible := send(NS.Rect, screen, "visibleFrame")
		w, h = min(w, f64(visible.size.width)), min(h, f64(visible.size.height) - 28)
	}
	wcls := objc_class(&window_class, "NVWindow", "NSWindow", {{"sendEvent:", auto_cast window_send_event, "v@:@"}})
	wnd := (^AK.Window)(send(^NS.Object, (^NS.Object)(rawptr(wcls)), "alloc"))->initWithContentRect(
		{{0, 0}, {NS.Float(w), NS.Float(h)}},
		{.Resizable, .Closable, .Titled, .Miniaturizable},
		.Buffered,
		false,
	)
	g_macos.window = wnd
	// An empty toolbar: full screen hides a toolbar-less window's title bar, and its accessories
	// with it, until the pointer reaches the top. Unified compact keeps the bar low.
	toolbar := send(^NS.Object, send(^NS.Object, objc_class_object("NSToolbar"), "alloc"), "initWithIdentifier:", ns_string("nv"))
	send(nil, wnd, "setToolbarStyle:", NS.Integer(4)) // NSWindowToolbarStyleUnifiedCompact
	send(nil, wnd, "setToolbar:", toolbar)
	toolbar->release()
	send(nil, wnd, "setContentSize:", NS.Size{NS.Float(w), NS.Float(h)})
	content :=content_view_new({{0, 0}, {NS.Float(w), NS.Float(h)}})
	wnd->setContentView(content)
	// NSWindowDidResizeNotification: zooms and full screen too.
	center := send(^NS.Object, objc_class_object("NSNotificationCenter"), "defaultCenter")
	send(nil, center, "addObserver:selector:name:object:", content, intrinsics.objc_find_selector("nvWindowDidResize:"), ns_string("NSWindowDidResizeNotification"), wnd)
	send(nil, center, "addObserver:selector:name:object:", content, intrinsics.objc_find_selector("nvScrollerStyleChanged:"), ns_string("NSPreferredScrollerStyleDidChangeNotification"), NS.id(nil))
	content->release() // the window owns it
	g_macos.content = content
	nav_install_back_button()
	callback_enter()
	nav_show_root()
	callback_exit()
	wnd->center()
	wnd->makeKeyAndOrderFront(nil)

	app->activateIgnoringOtherApps(true)
	app->run()
}

@(private)
_immersive_changed :: proc() {}

@(private = "file") window_class: NS.Class // NVWindow

// NVWindow's sendEvent:: a Scroll's hdrag and barrier see the left button first (scroll_mouse_event).
@(private = "file")
window_send_event :: proc "c" (self: NS.id, _: NS.SEL, e: NS.id) {
	context = g_macos.ctx
	if scroll_mouse_event((^NS.Object)(self), (^NS.Object)(e)) do return
	window_send_super((^NS.Object)(self), (^NS.Object)(e))
}

// NSWindow's own sendEvent:.
@(private)
window_send_super :: proc "c" (win, e: ^NS.Object) {
	objc_send_super_1(NS.id(win), window_class, intrinsics.objc_find_selector("sendEvent:"), NS.id(e))
}

// Whether the first responder is v or inside it (an edited field's field editor is).
@(private)
macos_focus_within :: proc(v: ^NS.Object) -> bool {
	first := send(^NS.Object, g_macos.window, "firstResponder")
	if first == nil || !send(NS.BOOL, first, "isKindOfClass:", intrinsics.objc_find_class("NSView")) do return false
	return bool(send(NS.BOOL, first, "isDescendantOf:", v))
}

@(private)
macos_unfocus_within :: proc(v: ^NS.Object) {
	if macos_focus_within(v) do g_macos.window->makeFirstResponder(nil)
}

// The standard menus (app, Edit, Window): AppKit's key equivalents (⌘Q, ⌘H, ⌘C, ⌘M, …) live in them.
@(private)
macos_main_menu_install :: proc(app: ^AK.Application) {
	CMD :: NS.UInteger(1 << 20)
	OPT :: NS.UInteger(1 << 19)
	SHIFT :: NS.UInteger(1 << 17)
	item :: proc(menu: ^AK.Menu, title: ^NS.String, action: cstring, key: string, mask := CMD) {
		it := menu->addItemWithTitle(title, OBJC.sel_registerName(action), ns_string(key))
		if mask != CMD do send(nil, it, "setKeyEquivalentModifierMask:", mask)
	}
	separator :: proc(menu: ^AK.Menu) { menu->addItem(send(^AK.MenuItem, objc_class_object("NSMenuItem"), "separatorItem")) }
	submenu :: proc(bar: ^AK.Menu, title: ^NS.String) -> ^AK.Menu {
		top := AK.MenuItem.alloc()->init()
		bar->addItem(top)
		menu := AK.Menu.alloc()->initWithTitle(title)
		top->setSubmenu(menu)
		menu->release()
		top->release()
		return menu
	}

	NS.scoped_autoreleasepool() // no pool before app->run; the menus retain what they keep
	name := send(^NS.String, send(^NS.Object, objc_class_object("NSBundle"), "mainBundle"), "objectForInfoDictionaryKey:", ns_string("CFBundleName"))
	if name == nil do name = send(^NS.String, send(^NS.Object, objc_class_object("NSProcessInfo"), "processInfo"), "processName")

	bar := AK.Menu.alloc()->init()
	defer bar->release()

	m := submenu(bar, name)
	item(m, send(^NS.String, ns_string("Hide "), "stringByAppendingString:", name), "hide:", "h")
	item(m, ns_string("Hide Others"), "hideOtherApplications:", "h", CMD | OPT)
	item(m, ns_string("Show All"), "unhideAllApplications:", "")
	separator(m)
	item(m, send(^NS.String, ns_string("Quit "), "stringByAppendingString:", name), "terminate:", "q")

	m = submenu(bar, ns_string("Edit"))
	item(m, ns_string("Undo"), "undo:", "z")
	item(m, ns_string("Redo"), "redo:", "z", CMD | SHIFT)
	separator(m)
	item(m, ns_string("Cut"), "cut:", "x")
	item(m, ns_string("Copy"), "copy:", "c")
	item(m, ns_string("Paste"), "paste:", "v")
	item(m, ns_string("Select All"), "selectAll:", "a")

	m = submenu(bar, ns_string("Window"))
	item(m, ns_string("Minimize"), "performMiniaturize:", "m")
	item(m, ns_string("Zoom"), "performZoom:", "")
	send(nil, app, "setWindowsMenu:", m)
	// One window: no tab bar, nor its items in the Window menu.
	send(nil, objc_class_object("NSWindow"), "setAllowsAutomaticWindowTabbing:", NS.BOOL(false))

	app->setMainMenu(bar)
}

// applicationWillTerminate runs the quit handler.
@(private)
_quit :: proc() {
	AK.Application.sharedApplication()->terminate(nil)
}

// application:openURLs: (which AppKit prefers over openFile:): each file URL's path to the open handler.
@(private)
macos_open_urls :: proc(_: ^AK.Application, urls: ^NS.Array) {
	n := send(NS.UInteger, urls, "count")
	for i in 0 ..< n {
		url := send(^NS.Object, urls, "objectAtIndex:", i)
		if url == nil || !send(NS.BOOL, url, "isFileURL") do continue
		path := send(cstring, send(^NS.Object, url, "path"), "UTF8String")
		if path != nil do open_files_notify(string(path))
	}
}
