#+build darwin:default
#+private
package nv

// macOS automation (automation.odin): the window's frame view, title bar included, in points
// with the origin top-left; AppKit's own hit test; the title bar accessories' buttons as the bar.

import "base:runtime"
import "core:strings"
import NS "core:sys/darwin/Foundation"

auto_frame_view :: proc() -> ^NS.Object {
	if g_macos.content == nil do return nil
	return send(^NS.Object, (^NS.Object)(g_macos.content), "superview")
}

_auto_window :: proc() -> [4]f64 {
	fv := auto_frame_view()
	if fv == nil do return {}
	b := send(NS.Rect, fv, "bounds")
	return {0, 0, f64(b.size.width), f64(b.size.height)}
}

_auto_rect :: proc(v: View) -> ([4]f64, bool) {
	o := (^NS.Object)(v)
	if o == nil || send(^NS.Object, o, "window") != (^NS.Object)(g_macos.window) do return {}, false
	if send(NS.BOOL, o, "isHiddenOrHasHiddenAncestor") do return {}, false
	r := send(NS.Rect, o, "convertRect:toView:", send(NS.Rect, o, "bounds"), NS.id(nil))
	win := _auto_window()
	return {f64(r.origin.x), win[3] - f64(r.origin.y) - f64(r.size.height), f64(r.size.width), f64(r.size.height)}, true
}

// AppKit's hitTest: is the view a click reaches, so `click` changes nothing.
_auto_hit :: proc(x, y: f64, click: bool) -> View {
	fv := auto_frame_view()
	if fv == nil do return nil
	win := _auto_window()
	return View(send(^NS.Object, fv, "hitTest:", NS.Point{NS.Float(x), NS.Float(win[3] - y)}))
}

_auto_within :: proc(inner, outer: View) -> bool {
	if inner == nil || outer == nil do return false
	return bool(send(NS.BOOL, (^NS.Object)(inner), "isDescendantOf:", (^NS.Object)(outer)))
}

_auto_parent :: proc(v: View) -> View {
	return View(send(^NS.Object, (^NS.Object)(v), "superview"))
}

// The attached accessories with bar buttons: back, menu and the actions' (the leading one holds
// only the app's view).
auto_accessories :: proc() -> (vcs: [3]^NS.Object, n: int) {
	if g_macos.back_attached && g_macos.back != nil { vcs[n] = (^NS.Object)(g_macos.back); n += 1 }
	if g_macos.menu_attached && g_macos.menu != nil { vcs[n] = (^NS.Object)(g_macos.menu); n += 1 }
	if g_macos.actions != nil { vcs[n] = (^NS.Object)(g_macos.actions); n += 1 }
	return
}

_auto_chrome :: proc(out: ^[dynamic]Auto_Element, allocator: runtime.Allocator) {
	button_class := objc_class_object("NSButton")
	vcs, n := auto_accessories()
	for vc in vcs[:n] {
		container := send(^NS.Object, vc, "view")
		subviews := send(^NS.Array, container, "subviews")
		for i in 0 ..< int(send(NS.UInteger, subviews, "count")) {
			b := send(^NS.Object, subviews, "objectAtIndex:", NS.UInteger(i))
			if !send(NS.BOOL, b, "isKindOfClass:", button_class) do continue
			if _, ok := auto_widget_of(View(b)); ok do continue // an app's button in the trailing view
			r, shown := _auto_rect(View(b))
			if !shown do continue
			tip: string
			if vc == (^NS.Object)(g_macos.back) {
				tip = "Back"
			} else if vc == (^NS.Object)(g_macos.menu) {
				tip = "Menu"
			} else if vc == (^NS.Object)(g_macos.actions) {
				if h := (^Action_Handle)(uintptr(object_tag(b))); h != nil do tip = h.action.title
			}
			append(out, Auto_Element{kind = .Chrome, type = "IconButton", tooltip = strings.clone(tip, allocator), rect = r, view = View(b)})
		}
	}
}

_auto_chrome_tap :: proc(v: View) -> bool {
	button_class := objc_class_object("NSButton")
	vcs, n := auto_accessories()
	for o := (^NS.Object)(v); o != nil; o = send(^NS.Object, o, "superview") {
		if !send(NS.BOOL, o, "isKindOfClass:", button_class) do continue
		for vc in vcs[:n] do if _auto_within(View(o), View(send(^NS.Object, vc, "view"))) {
			send(nil, o, "performClick:", NS.id(nil))
			return true
		}
		return false
	}
	return false
}

// The first responder; while a text field edits, that is the window's field editor, whose delegate
// is the field.
_auto_focused :: proc() -> View {
	if g_macos.window == nil do return nil
	fr := send(^NS.Object, g_macos.window, "firstResponder")
	if fr != nil && send(NS.BOOL, fr, "isKindOfClass:", objc_class_object("NSTextView")) && send(NS.BOOL, fr, "isFieldEditor") {
		return View(send(^NS.Object, fr, "delegate"))
	}
	return View(fr)
}

// The frame view drawn into a bitmap of `scale` pixels per point, as PNG.
_auto_png :: proc(scale: f64, allocator: runtime.Allocator) -> ([]u8, int, int, bool) {
	fv := auto_frame_view()
	if fv == nil || scale <= 0 do return nil, 0, 0, false
	NS.scoped_autoreleasepool()
	bounds := send(NS.Rect, fv, "bounds")
	w, h := max(1, int(f64(bounds.size.width) * scale + 0.5)), max(1, int(f64(bounds.size.height) * scale + 0.5))
	rep := send(^NS.Object, objc_class_object("NSBitmapImageRep"), "alloc")
	rep = send(^NS.Object, rep, "initWithBitmapDataPlanes:pixelsWide:pixelsHigh:bitsPerSample:samplesPerPixel:hasAlpha:isPlanar:colorSpaceName:bytesPerRow:bitsPerPixel:",
		rawptr(nil), NS.Integer(w), NS.Integer(h), NS.Integer(8), NS.Integer(4), NS.BOOL(true), NS.BOOL(false),
		ns_string("NSCalibratedRGBColorSpace"), NS.Integer(0), NS.Integer(0))
	if rep == nil do return nil, 0, 0, false
	send(nil, rep, "autorelease")
	send(nil, rep, "setSize:", bounds.size) // points: the view draws at w / width pixels per point
	send(nil, fv, "cacheDisplayInRect:toBitmapImageRep:", bounds, rep)
	png := send(^NS.Data, rep, "representationUsingType:properties:", NS.UInteger(4), NS.id(nil)) // PNG
	if png == nil do return nil, 0, 0, false
	bytes := ([^]u8)(send(rawptr, png, "bytes"))[:send(NS.UInteger, png, "length")]
	out := make([]u8, len(bytes), allocator)
	copy(out, bytes)
	return out, w, h, true
}
