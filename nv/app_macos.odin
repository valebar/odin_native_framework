#+build darwin:default
#+private
package nv

// macOS app backend: one NSWindow whose content view is a container holding the pages
// (nav_macos.odin) and the dialogs (dialog_macos.odin), and whose title bar carries the back
// button and the page's action buttons.

import "base:intrinsics"
import "base:runtime"
import NS "core:sys/darwin/Foundation"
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
	theme_start()

	// The size asked for (window_set_size), within the screen's visible area less the title bar.
	w, h := window_initial_size()
	if screen := send(^NS.Object, objc_class_object("NSScreen"), "mainScreen"); screen != nil {
		visible := send(NS.Rect, screen, "visibleFrame")
		w, h = min(w, f64(visible.size.width)), min(h, f64(visible.size.height) - 28)
	}
	wnd := AK.Window.alloc()->initWithContentRect(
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
