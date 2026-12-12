#+build darwin:default
#+private
package nv

// macOS theme backend. The mode is NSApp.appearance (Aqua, DarkAqua, or nil to follow the
// system), and the widgets use AppKit's dynamic colors, so they recolor themselves. The window's
// content view is an NVContentView (app_macos.odin) whose viewDidChangeEffectiveAppearance
// reports every change, the system's included.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"
import AK "vendor:darwin/AppKit"
import OBJC "core:sys/darwin/ObjectiveC"

@(private) APPEARANCE_AQUA      :: "NSAppearanceNameAqua"
@(private) APPEARANCE_DARK_AQUA :: "NSAppearanceNameDarkAqua"

@(private)
_theme_system_dark :: proc() -> bool {
	appearance := send(^NS.Object, AK.Application.sharedApplication(), "effectiveAppearance")
	names := [2]^NS.Object{NS.AT(APPEARANCE_AQUA), NS.AT(APPEARANCE_DARK_AQUA)}
	best := send(^NS.String, appearance, "bestMatchFromAppearancesWithNames:", array_with_objects(&names[0], 2))
	return best != nil && send(NS.BOOL, best, "isEqualToString:", NS.AT(APPEARANCE_DARK_AQUA))
}

@(private)
_theme_system_accent :: proc() -> Color {
	return apple_color_components(send(^NS.Object, AK.Color, "controlAccentColor"))
}

@(private)
_theme_apply_mode :: proc() {
	appearance := NS.id(nil)
	switch g_theme.mode {
	case .System:
	case .Light: appearance = NS.id(send(^Appearance, Appearance, "appearanceNamed:", NS.AT(APPEARANCE_AQUA)))
	case .Dark:  appearance = NS.id(send(^Appearance, Appearance, "appearanceNamed:", NS.AT(APPEARANCE_DARK_AQUA)))
	}
	send(nil, AK.Application.sharedApplication(), "setAppearance:", appearance)
}

// Dynamic colors follow on their own.
@(private)
_theme_recolor :: proc() {}

@(private = "file") content_class: NS.Class

// The window's content view: a flipped NSView that reports appearance changes and sizes the pages.
@(private)
content_view_new :: proc(frame: NS.Rect) -> ^AK.View {
	cls := content_class
	if cls == nil {
		cls = OBJC.objc_allocateClassPair(intrinsics.objc_find_class("NSView"), "NVContentView", 0)
		OBJC.class_addMethod(cls, intrinsics.objc_find_selector("viewDidChangeEffectiveAppearance"), auto_cast content_appearance_changed, "v@:")
		OBJC.class_addMethod(cls, intrinsics.objc_find_selector("nvWindowDidResize:"), auto_cast content_window_resized, "v@:@")
		OBJC.class_addMethod(cls, intrinsics.objc_find_selector("nvScrollerStyleChanged:"), auto_cast content_scroller_style_changed, "v@:@")
		OBJC.class_addMethod(cls, intrinsics.objc_find_selector("isFlipped"), auto_cast canvas_yes, "B@:")
		OBJC.class_addMethod(cls, intrinsics.objc_find_selector("setFrameSize:"), auto_cast content_set_frame_size, "v@:{CGSize=dd}")
		OBJC.objc_registerClassPair(cls)
		content_class = cls
	}
	return send(^AK.View, (^AK.View)(OBJC.class_createInstance(cls, 0)), "initWithFrame:", frame) // owned
}

// The window's content size changed (app_macos.odin subscribes it).
@(private)
content_window_resized :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_macos.ctx
	frame := send(NS.Rect, (^NS.Object)(self), "frame")
	window_size_notify(f64(frame.size.width), f64(frame.size.height))
}

// Legacy and overlay scrollers swapped (a mouse plugged in): a Scroll's child takes the bar's width
// again (_scroll_bar_width).
@(private)
content_scroller_style_changed :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	context = g_macos.ctx
	callback_enter()
	defer callback_exit()
	g_layout_dirty = true
}

// The pages take the content view's size; the dialog cards stay centred.
@(private)
content_set_frame_size :: proc "c" (self: NS.id, cmd: NS.SEL, size: NS.Size) {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(content_class)} // not the isa's: a KVO subclass would recurse
	(proc "c" (^OBJC.objc_super, NS.SEL, NS.Size))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, size)
	context = g_macos.ctx
	if len(g_nav) == 0 do return
	w, h := f64(size.width), f64(size.height)
	for e in g_nav[:len(g_nav) - 1] do e.size = {w, h}
	nav_layout_notify(g_nav[len(g_nav) - 1], w, h)
	dialog_cards_center()
}

@(private)
content_appearance_changed :: proc "c" (self: NS.id, _: NS.SEL) {
	context = g_macos.ctx
	theme_notify()
}
