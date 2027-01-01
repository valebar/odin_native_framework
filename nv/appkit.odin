#+build darwin
#+private
package nv

// Objective-C helpers shared by the macOS and iOS backends: `send`, `ns_string`, runtime classes
// and ownership (objc_class, objc_own), the bar's action target and the anchor helpers (inside a
// few macOS controls; the core lays out the widgets, node_macos.odin / node_ios.odin).
// The AppKit-only bindings are in appkit_macos.odin, the UIKit ones in uikit.odin.

import "base:intrinsics"
import "core:math"
import NS "core:sys/darwin/Foundation"
import OBJC "core:sys/darwin/ObjectiveC"

@(private) send :: intrinsics.objc_send

ROW_ID :: "nv_row" // list cell reuse identifier

// Copies bytes, so the Odin string may be freed afterwards. Autoreleased.
ns_string :: proc "c" (s: string) -> ^NS.String {
	str := send(^NS.String, NS.String, "alloc")
	str = send(^NS.String, str, "initWithBytes:length:encoding:", raw_data(s), NS.UInteger(len(s)), NS.StringEncoding(NS.UTF8StringEncoding))
	send(nil, str, "autorelease")
	return str
}

// A method for objc_class: selector name, IMP (a `proc "c" (self: NS.id, _: NS.SEL, ..)`, passed
// through auto_cast) and its type encoding.
Objc_Method :: struct {
	sel:   cstring,
	imp:   NS.IMP,
	types: cstring,
}

// Registers `name` as a runtime subclass of `super` with `methods` (`protocols`, `class_methods`) the first time
// it is called with `cls^` nil, stores the class in `cls^` and returns it. Every backend delegate,
// target and view subclass goes through here; `cls` is the caller's package-level cache.
objc_class :: proc(cls: ^NS.Class, name, super: cstring, methods: []Objc_Method, protocols: []cstring = nil, class_methods: []Objc_Method = nil) -> NS.Class {
	if cls^ != nil do return cls^
	c := OBJC.objc_allocateClassPair(OBJC.objc_lookUpClass(super), name, 0)
	for m in methods do OBJC.class_addMethod(c, OBJC.sel_registerName(m.sel), OBJC.IMP(m.imp), m.types)
	for m in class_methods do OBJC.class_addMethod(OBJC.object_getClass(NS.id(c)), OBJC.sel_registerName(m.sel), OBJC.IMP(m.imp), m.types)
	for p in protocols do OBJC.class_addProtocol(c, OBJC.objc_getProtocol(p))
	OBJC.objc_registerClassPair(c)
	cls^ = c
	return c
}

// [super cmd] for a no-argument, void method of `cls` (an objc_class subclass), from its IMP.
objc_send_super :: proc "c" (self: NS.id, cls: NS.Class, cmd: NS.SEL) {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(cls)}
	(proc "c" (^OBJC.objc_super, NS.SEL))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd)
}

// [super cmd] for a no-argument BOOL method of `cls` (resignFirstResponder).
objc_send_super_bool :: proc "c" (self: NS.id, cls: NS.Class, cmd: NS.SEL) -> NS.BOOL {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(cls)}
	return (proc "c" (^OBJC.objc_super, NS.SEL) -> NS.BOOL)(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd)
}

// [super cmd a] for a void method of one object (sendEvent:, scrollWheel:).
objc_send_super_1 :: proc "c" (self: NS.id, cls: NS.Class, cmd: NS.SEL, a: NS.id) {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(cls)}
	(proc "c" (^OBJC.objc_super, NS.SEL, NS.id))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, a)
}

// [super cmd a b] for a void method of two objects (pressesBegan:withEvent:).
objc_send_super_2 :: proc "c" (self: NS.id, cls: NS.Class, cmd: NS.SEL, a, b: NS.id) {
	sup := OBJC.objc_super{receiver = self, super_class = OBJC.class_getSuperclass(cls)}
	(proc "c" (^OBJC.objc_super, NS.SEL, NS.id, NS.id))(rawptr(OBJC.objc_msgSendSuper))(&sup, cmd, a, b)
}

// class_createInstance with room for one pointer in the indexed ivars, set to `h`. Owned, like
// alloc; a view subclass still needs its initWithFrame:, a plain delegate needs no init.
objc_alloc_with_handle :: proc(cls: NS.Class, h: ^$T) -> NS.id {
	obj := OBJC.class_createInstance(cls, size_of(^T))
	(^^T)(OBJC.object_getIndexedIvars(obj))^ = h
	return obj
}

// The handle stored by objc_alloc_with_handle; contextless so an IMP can read it first and then
// set `context = h.ctx`.
objc_handle :: #force_inline proc "c" (self: NS.id, $T: typeid) -> ^T {
	return (^^T)(OBJC.object_getIndexedIvars(self))^
}

// A Scroll's NVScrollWatch (scroll_macos.odin: the clip view's bounds; scroll_ios.odin: the
// delegate's scrollViewDidScroll:): the offset last reported.
Scroll_Watch :: struct {
	h:    ^Scroll_State,
	last: f64,
}

// The offset moved: reported when it changed.
scroll_watch :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	w := objc_handle(self, Scroll_Watch)
	context = g_main_ctx
	off := _scroll_offset(w.h)
	if off == w.last do return
	w.last = off
	scroll_scrolled(w.h)
}

// Hands the creator's +1 on `obj` to the current scope (see Scope), which autoreleases it when
// the page or dialog body dies: autoreleased, not released, since that may happen right after a
// pop from the object's own action. Parents hold references of their own (addSubview,
// addArrangedSubview), so the views go once the tree is gone.
objc_own :: proc(obj: $T) -> T {
	scope_on_dispose(objc_autorelease, rawptr(obj))
	return obj
}

@(private)
objc_autorelease :: proc(data: rawptr) {
	send(nil, (^NS.Object)(data), "autorelease")
}

// Weak delegate / data source slots are cleared when the scope dies, so a view that outlives its
// delegate for a moment (the autorelease pool drains in any order) never calls a dead one.
objc_clear_delegate_on_dispose :: proc(obj: rawptr) {
	scope_on_dispose(proc(data: rawptr) { send(nil, (^NS.Object)(data), "setDelegate:", NS.id(nil)) }, obj)
}

objc_clear_data_source_on_dispose :: proc(obj: rawptr) {
	scope_on_dispose(proc(data: rawptr) { send(nil, (^NS.Object)(data), "setDataSource:", NS.id(nil)) }, obj)
}

// SF Symbol names by Icon (macOS 11+ / iOS 13+); "" shows the title as text.
@(private) sf_symbol_names := [Icon]string{
	.None     = "",
	.Add      = "plus",
	.Edit     = "pencil",
	.Delete   = "trash",
	.Search   = "magnifyingglass",
	.Share    = "square.and.arrow.up",
	.Settings = "gearshape",
	.Refresh  = "arrow.clockwise",
	.Done     = "checkmark",
	.Info     = "info.circle",
	.More     = "ellipsis",
	.Close    = "xmark",
	.Menu     = "line.3.horizontal",
	.Home     = "house",
	.Star     = "star",
	.Person   = "person",
	.Hub      = "", // none: Material's hub is drawn (icon_apple.odin); point.3.connected.trianglepath.dotted read as another icon
	.Person_Add= "person.badge.plus",
	.Shield    = "lock.shield",
	.Calendar  = "calendar",
	.Verified  = "checkmark.seal",
	.Download  = "square.and.arrow.down",
	.Help      = "questionmark.circle",
	.Copy = "doc.on.doc",
	.Upload = "arrow.up.doc",
	.Save = "tray.and.arrow.down",
	.Swap = "arrow.left.arrow.right",
	.Lock_Reset = "lock.rotation",
}

// nvAction: for the bar's action buttons on both platforms. `sender` is the NSButton /
// UIBarButtonItem; its tag is the ^Action_Handle.
@(private)
nav_action_clicked :: proc "c" (self: NS.id, _: NS.SEL, sender: NS.id) {
	h := (^Action_Handle)(uintptr(object_tag((^NS.Object)(sender))))
	context = h.ctx
	action_notify(h)
}

// NSControl / UIBarItem tag: room for a pointer.
object_set_tag :: proc "c" (o: ^NS.Object, tag: NS.Integer) {
	send(nil, o, "setTag:", tag)
}

object_tag :: proc "c" (o: ^NS.Object) -> NS.Integer {
	return send(NS.Integer, o, "tag")
}

// Autoreleased array of the given objects (which it retains).
array_with_objects :: proc "c" (objects: [^]^NS.Object, count: int) -> ^NS.Array {
	return send(^NS.Array, NS.Array, "arrayWithObjects:count:", objects, NS.UInteger(count))
}

// NSLayoutConstraint exists in both AppKit and UIKit.
@(objc_class="NSLayoutConstraint")
Layout_Constraint :: struct { using _: NS.Object }

// NSLayoutPriority / UILayoutPriority
LAYOUT_PRIORITY_REQUIRED :: f32(1000)
LAYOUT_PRIORITY_FITTING  :: f32(50) // NSLayoutPriorityFittingSizeCompression

// NSLayoutAnchor exists in both AppKit and UIKit.
@(objc_class="NSLayoutAnchor")
Layout_Anchor :: struct { using _: NS.Object }

anchor_top      :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "topAnchor") }
anchor_bottom   :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "bottomAnchor") }
anchor_leading  :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "leadingAnchor") }
anchor_trailing :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "trailingAnchor") }
anchor_center_x :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "centerXAnchor") }
anchor_center_y :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "centerYAnchor") }
anchor_width    :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "widthAnchor") }
anchor_height   :: proc "c" (v: ^NS.Object) -> ^Layout_Anchor { return send(^Layout_Anchor, v, "heightAnchor") }

// Activates `a == b`.
layout_anchor_equal :: proc "c" (a, b: ^Layout_Anchor) {
	c := send(^Layout_Constraint, a, "constraintEqualToAnchor:", b)
	send(nil, c, "setActive:", NS.BOOL(true))
}

// Activates `a == b + constant`.
layout_anchor_equal_offset :: proc "c" (a, b: ^Layout_Anchor, constant: NS.Float) {
	c := send(^Layout_Constraint, a, "constraintEqualToAnchor:constant:", b, constant)
	send(nil, c, "setActive:", NS.BOOL(true))
}

// Activates `a <= b + constant`.
layout_anchor_at_most :: proc "c" (a, b: ^Layout_Anchor, constant: NS.Float) {
	c := send(^Layout_Constraint, a, "constraintLessThanOrEqualToAnchor:constant:", b, constant)
	send(nil, c, "setActive:", NS.BOOL(true))
}

// Activates `a == constant` at the given priority (below Required it yields to other constraints).
layout_anchor_constant :: proc "c" (a: ^Layout_Anchor, constant: NS.Float, priority: f32) {
	c := send(^Layout_Constraint, a, "constraintEqualToConstant:", constant)
	send(nil, c, "setPriority:", priority)
	send(nil, c, "setActive:", NS.BOOL(true))
}

// Activates `a == b` at the given priority.
layout_anchor_equal_priority :: proc "c" (a, b: ^Layout_Anchor, priority: f32) {
	c := send(^Layout_Constraint, a, "constraintEqualToAnchor:", b)
	send(nil, c, "setPriority:", priority)
	send(nil, c, "setActive:", NS.BOOL(true))
}

// `r` with its edges on whole pixels at `scale`. A half pixel (a centred view) rounds up on both
// edges, whatever the float noise, so the size stays.
pixel_rect :: proc(r: NS.Rect, scale: f64) -> NS.Rect {
	snap :: proc(x, scale: f64) -> f64 { return math.floor(x * scale + 0.5 + 1e-6) / scale }
	x0, y0 := snap(f64(r.origin.x), scale), snap(f64(r.origin.y), scale)
	x1, y1 := snap(f64(r.origin.x + r.size.width), scale), snap(f64(r.origin.y + r.size.height), scale)
	return {{NS.Float(x0), NS.Float(y0)}, {NS.Float(x1 - x0), NS.Float(y1 - y0)}}
}

// ---- Scaffold pieces shared by both backends (see Scaffold); setHidden: is the same selector on
// NSView and UIView ----

// A hidden arranged subview drops out of a UIStackView's layout; on macOS the core's layout skips it.
@(private)
_view_set_hidden :: proc(v: View, hidden: bool) {
	send(nil, (^NS.Object)(v), "setHidden:", NS.BOOL(hidden))
	when IS_IOS {
		if !hidden do canvas_wake_hidden((^NS.Object)(v))
	} else {
		if hidden do cursor_view_hidden(v)
	}
}

// A class looked up by name, as a receiver for class methods (objc_send wants a typed receiver).
@(private)
objc_class_object :: proc "c" (name: cstring) -> ^NS.Object {
	return (^NS.Object)(rawptr(OBJC.objc_lookUpClass(name)))
}

@(private)
_post_delayed :: proc(ms: int, t: ^Timer) {
	dispatch_after_f(dispatch_time(0, i64(max(ms, 0)) * 1_000_000), &_dispatch_main_q, t, timer_main)
}

// dispatch_async_f is thread-safe.
@(private)
_post_timer :: proc(t: ^Timer) {
	dispatch_async_f(&_dispatch_main_q, t, timer_main)
}

@(private)
timer_main :: proc "c" (ctx: rawptr) {
	timer_fire((^Timer)(ctx))
}

// The FAB's icon at the Material size (24pt), from the SF Symbol named for `icon`; nil for none.
// Autoreleased. NSImageSymbolConfiguration / UIImageSymbolConfiguration (macOS 11 / iOS 13).
@(private)
fab_symbol :: proc "c" (icon: Icon) -> ^NS.Object {
	name := sf_symbol_names[icon]
	if name == "" do return nil
	img, cfg: ^NS.Object
	when IS_IOS {
		img = send(^NS.Object, objc_class_object("UIImage"), "systemImageNamed:", ns_string(name))
		cfg = send(^NS.Object, objc_class_object("UIImageSymbolConfiguration"), "configurationWithPointSize:", NS.Float(20))
	} else {
		img = send(^NS.Object, objc_class_object("NSImage"), "imageWithSystemSymbolName:accessibilityDescription:", ns_string(name), (^NS.String)(nil))
		cfg = send(^NS.Object, objc_class_object("NSImageSymbolConfiguration"), "configurationWithPointSize:weight:", NS.Float(20), NS.Float(0))
	}
	if img == nil do return nil
	return send(^NS.Object, img, "imageWithSymbolConfiguration:", cfg)
}

// The FAB's round accent background and shadow, on its layer (the macOS button is made
// layer-backed first). Its size is NVFabButton's intrinsic one.
@(private)
fab_style :: proc "c" (v: ^NS.Object, accent: Color) {
	layer := send(^NS.Object, v, "layer")
	send(nil, layer, "setBackgroundColor:", send(rawptr, canvas_color(accent), "CGColor"))
	send(nil, layer, "setCornerRadius:", NS.Float(28))
	send(nil, layer, "setShadowOpacity:", f32(0.3))
	send(nil, layer, "setShadowRadius:", NS.Float(4))
	send(nil, layer, "setShadowOffset:", NS.Size{0, IS_IOS ? 2 : -2}) // the macOS layer is not flipped
}
