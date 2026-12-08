#+build darwin:default
#+private
package nv

// macOS navigation backend: the pages are full-size subviews of the window's content view
// (g_macos.content), the pages below the top hidden, and the page title is the window title. The
// back button is a chevron NSButton in an NSTitlebarAccessoryViewController on the leading edge
// of the title bar, next to the window buttons, hidden on the root page. The page's actions are
// NSButtons in a second accessory on the trailing edge, rebuilt on every chrome update. The window
// has an empty unified-compact toolbar so the title bar stays visible in full screen. A page with
// its bar hidden (page_set_bar_hidden) leaves the window's title bar empty: no title, no accessories.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"
import OBJC "core:sys/darwin/ObjectiveC"

@(private)
_nav_push :: proc(e: ^Page_State) {
	root := (^AK.View)(e.root)
	if len(g_nav) > 1 do ak_view_set_hidden((^AK.View)(g_nav[len(g_nav) - 2].root), true)
	g_macos.content->addSubview(root) // added last: above the lower pages and their dialogs
	size := g_macos.content->bounds().size
	e.size = {f64(size.width), f64(size.height)} // the core lays it out at the end of the callback
	nav_update_chrome(e)
}

@(private)
_nav_pop :: proc(top, below: ^Page_State) -> bool {
	view_remove_from_superview((^AK.View)(top.root))
	ak_view_set_hidden((^AK.View)(below.root), false)
	nav_update_chrome(below)
	return true
}

// _nav_pop already removed the root from the window, so the scope can go: it autoreleases the
// page's views rather than releasing them, since when pop() runs from a button on the page itself
// the button's action is still on the stack. The pool drains once the event is handled.
@(private)
_nav_release :: proc(e: ^Page_State) {
	scope_retire(e.scope)
}

// The bar shows the top page only; a lower page's changes are picked up when it is shown again.
@(private)
_nav_chrome_changed :: proc(e: ^Page_State, parts: Chrome_Parts) {
	if e != g_nav[len(g_nav) - 1] do return
	if parts & {.Menu, .Bar_Hidden} != {} {
		nav_update_chrome(e)
		return
	}
	if .Title in parts do g_macos.window->setTitle(ns_string(e.bar_hidden ? "" : e.page.title))
	if .Leading in parts do nav_rebuild_leading(e)
	if parts & {.Actions, .Trailing} != {} do nav_rebuild_actions(e) // the trailing view shares the actions' accessory
}

@(private)
nav_update_chrome :: proc(e: ^Page_State) {
	g_macos.window->setTitle(ns_string(e.bar_hidden ? "" : e.page.title))
	// AppKit's accessory `hidden` property only applies to Top/Bottom, not Leading.
	// Detach on the root so both the button and its reserved titlebar space disappear.
	show_back := len(g_nav) > 1 && !e.bar_hidden
	if show_back != g_macos.back_attached {
		if show_back {
			window_add_titlebar_accessory(g_macos.window, g_macos.back)
		} else {
			window_remove_titlebar_accessory(g_macos.window, g_macos.back)
		}
		g_macos.back_attached = show_back
	}
	show_menu := nav_shows_menu(e) && !e.bar_hidden
	if show_menu != g_macos.menu_attached {
		if show_menu {
			window_add_titlebar_accessory(g_macos.window, g_macos.menu)
		} else {
			window_remove_titlebar_accessory(g_macos.window, g_macos.menu)
		}
		g_macos.menu_attached = show_menu
	}
	nav_rebuild_leading(e) // after back / menu: leading accessories line up in the order they are added
	nav_rebuild_actions(e)
}

// The page's leading view in a container of its natural size (the core's), centred vertically in
// the title bar. Recreated like the actions, so it is always added after back / menu, and again
// when the core gives the view another size (nav_bar_view_place); the view itself belongs to the
// page's scope and only moves between containers.
@(private)
nav_rebuild_leading :: proc(e: ^Page_State) {
	if g_macos.leading != nil {
		container := send(^AK.View, g_macos.leading, "view")
		send(nil, container, "retain")
		send(nil, container, "autorelease")
		window_remove_titlebar_accessory(g_macos.window, g_macos.leading)
		g_macos.leading = nil
	}
	if e.bar_leading == nil || e.bar_hidden do return

	view := (^AK.View)(e.bar_leading)
	size := node_natural(node_of(e.bar_leading))
	bar := max(f64(send(NS.Rect, send(^AK.View, g_macos.back, "view"), "frame").size.height), size.y) // a title bar's accessory height
	container := AK.View.alloc()->initWithFrame({{0, 0}, {NS.Float(size.x + 12), NS.Float(bar)}})
	nav_bar_view_put(view, container, 6, bar, size)

	vc := titlebar_accessory_new()
	titlebar_accessory_set_view(vc, container)
	container->release()
	titlebar_accessory_set_layout_attribute(vc, LAYOUT_ATTRIBUTE_LEADING)
	window_add_titlebar_accessory(g_macos.window, vc)
	vc->release()
	g_macos.leading = vc
}

// A bar view at `x` in `container`, at the core's size, centred in its height and kept centred when
// AppKit resizes it.
@(private)
nav_bar_view_put :: proc(view, container: ^AK.View, x, height: f64, size: [2]f64) {
	view_set_frame(view, {{NS.Float(x), NS.Float((height - size.y) / 2)}, {NS.Float(size.x), NS.Float(size.y)}})
	view_set_autoresizing(view, RESIZE_MIN_Y_MARGIN | RESIZE_MAX_Y_MARGIN)
	container->addSubview(view)
}

// The core places a bar view at its natural size: its container is rebuilt for a new one.
@(private)
nav_bar_view_place :: proc(v: View, r: Rect) -> bool {
	if len(g_nav) == 0 do return false
	e := g_nav[len(g_nav) - 1]
	if v != e.bar_leading && v != e.bar_trailing do return false
	view := (^NS.Object)(v)
	if container := send(^NS.Object, view, "superview"); container != nil { // already that size (just rebuilt)
		size := send(NS.Rect, view, "frame").size
		if f64(size.width) == r.w && f64(size.height) == r.h do return true
	}
	if v == e.bar_leading do nav_rebuild_leading(e)
	else do nav_rebuild_actions(e)
	return true
}

// The accessory is recreated rather than resized: AppKit sizes it from its view's frame when it
// is added. The old buttons may be inside their own action right now, so their container is
// autoreleased before it is removed, like a popped page's root.
@(private)
nav_rebuild_actions :: proc(e: ^Page_State) {
	if g_macos.actions != nil {
		container := send(^AK.View, g_macos.actions, "view")
		send(nil, container, "retain")
		send(nil, container, "autorelease")
		window_remove_titlebar_accessory(g_macos.window, g_macos.actions)
		g_macos.actions = nil
	}
	if (len(e.actions) == 0 && e.bar_trailing == nil) || e.bar_hidden do return

	container := AK.View.alloc()->initWithFrame({})
	x, height: NS.Float = 6, 0
	// The page's bar_trailing first, at its natural size and centred vertically (nav_rebuild_leading's
	// rules); the view belongs to the page's scope and only moves between containers.
	trailing: [2]f64
	if e.bar_trailing != nil {
		trailing = node_natural(node_of(e.bar_trailing))
		x += NS.Float(trailing.x) + 6
		height = max(height, NS.Float(trailing.y))
	}
	for h in e.actions {
		action := intrinsics.objc_find_selector("nvAction:")
		title := ns_string(h.action.title)
		button: ^Button_View
		if image := apple_icon_image(h.action.icon, title, 16); image != nil {
			button = button_with_image((^AK.Image)(image), g_macos.nav_target, action)
			view_set_tool_tip(button, title)
		} else {
			button = button_push(title, g_macos.nav_target, action)
		}
		button_set_bezel_style(button, BEZEL_STYLE_TEXTURED_ROUNDED)
		object_set_tag(button, NS.Integer(uintptr(h)))
		send(nil, button, "sizeToFit")
		size := send(NS.Rect, button, "frame").size
		// Centred by a constraint: the container starts at a zero frame, so autoresizing would
		// give a taller title bar's extra height to the bottom margin alone.
		view_set_translates_autoresizing_mask(button, false)
		container->addSubview(button)
		layout_anchor_equal_offset(anchor_leading(button), anchor_leading(container), x)
		layout_anchor_equal(anchor_center_y(button), anchor_center_y(container))
		x += size.width + 6
		height = max(height, size.height)
	}
	view_set_frame(container, {{0, 0}, {x, height + 4}})
	if e.bar_trailing != nil do nav_bar_view_put((^AK.View)(e.bar_trailing), container, 6, f64(height + 4), trailing)

	vc := titlebar_accessory_new()
	titlebar_accessory_set_view(vc, container)
	container->release()
	titlebar_accessory_set_layout_attribute(vc, LAYOUT_ATTRIBUTE_TRAILING)
	window_add_titlebar_accessory(g_macos.window, vc)
	vc->release()
	g_macos.actions = vc
}

// The back button and the menu button (Flutter's drawer hamburger): one leading accessory each,
// attached only while it shows.
@(private)
nav_install_back_button :: proc() {
	cls := objc_class(&nav_target_class, "NVNavTarget", "NSObject", {
		{"nvBack:", auto_cast nav_back_clicked, "v@:@"},
		{"nvAction:", auto_cast nav_action_clicked, "v@:@"},
		{"nvMenu:", auto_cast nav_menu_clicked, "v@:@"},
	})
	target := OBJC.class_createInstance(cls, 0) // lives for the whole run
	g_macos.nav_target = target
	g_macos.back = nav_leading_accessory("chevron.backward", "Back", "nvBack:")
	g_macos.menu = nav_leading_accessory(sf_symbol_names[.Menu], "Menu", "nvMenu:")
}

// Returns an owned (+1) controller, kept while detached (also during the button's own callback).
@(private)
nav_leading_accessory :: proc(symbol, description: string, selector: cstring) -> ^Titlebar_Accessory_View_Controller {
	image := image_system_symbol(ns_string(symbol), ns_string(description))
	button := button_with_image(image, g_macos.nav_target, OBJC.sel_registerName(selector))
	button_set_bezel_style(button, BEZEL_STYLE_TEXTURED_ROUNDED)
	send(nil, button, "sizeToFit")
	size := send(NS.Rect, button, "frame").size

	// A plain container keeps the button centered in whatever height AppKit gives the accessory.
	container := AK.View.alloc()->initWithFrame({{0, 0}, {size.width + 12, size.height + 4}})
	view_set_frame(button, {{6, 2}, size})
	view_set_autoresizing(button, RESIZE_MIN_X_MARGIN | RESIZE_MAX_X_MARGIN | RESIZE_MIN_Y_MARGIN | RESIZE_MAX_Y_MARGIN)
	container->addSubview(button)

	vc := titlebar_accessory_new()
	titlebar_accessory_set_view(vc, container)
	container->release()
	titlebar_accessory_set_layout_attribute(vc, LAYOUT_ATTRIBUTE_LEADING)
	return vc
}

@(private)
nav_back_clicked :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_macos.ctx
	nav_back_notify()
}

@(private)
nav_menu_clicked :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_macos.ctx
	nav_menu_notify()
}
