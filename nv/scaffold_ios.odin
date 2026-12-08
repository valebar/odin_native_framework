#+build darwin:ios
#+private
package nv

// iOS scaffold backend; the visibility and the timer are shared (appkit.odin). The overlay is a
// UIView whose children are placed by anchor constraints. The scrim is an NVScrimView (a UIView)
// whose touchesEnded:withEvent: reports the tap; a UIView takes the touches that land on it, so
// the page under it gets nothing. The FAB is a system
// UIButton with the accent background and a 28pt corner radius on its layer, its SF Symbol tinted
// white. The tab bar is a standalone UITabBar whose NVTabBarDelegate reports the selection; it sits
// at the bottom of the page's safe area, so it ends above the home indicator.

import "base:intrinsics"
import NS "core:sys/darwin/Foundation"

@(private) scrim_class, fab_target_class, tab_delegate_class: NS.Class

// Owned by the current scope.
// The scrim already takes the touches; this keeps a hardware keyboard's focus off the page too.
@(private)
_view_set_enabled :: proc(v: View, enabled: bool) {
	send(nil, (^NS.Object)(v), "setUserInteractionEnabled:", NS.BOOL(enabled))
	if !enabled do send(NS.BOOL, (^NS.Object)(v), "endEditing:", NS.BOOL(true))
}

@(private)
scrim_new :: proc(h: ^Overlay_Handle) -> ^NS.Object {
	cls := objc_class(&scrim_class, "NVScrimView", "UIView", {
		{"touchesEnded:withEvent:", auto_cast scrim_touches_ended, "v@:@@"},
	})
	v := objc_own(send(^UI_View, (^UI_View)(objc_alloc_with_handle(cls, h)), "initWithFrame:", NS.Rect{}))
	ui_view_set_background_color(v, ui_color_with_white_alpha(0, 0.4))
	return v
}

@(private)
scrim_touches_ended :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id, _: NS.id) {
	h := objc_handle(self, Overlay_Handle)
	context = h.ctx
	overlay_scrim_notify(h)
}

@(private)
_fab_init :: proc(h: ^Fab_Handle) {
	cls := objc_class(&fab_target_class, "NVFabTarget", "NSObject", {
		{"nvFab:", auto_cast fab_clicked, "v@:@"},
	})
	t := objc_own(objc_alloc_with_handle(cls, h)) // not retained by the button
	f := &h.fab
	button := ui_button_system() // autoreleased
	objc_own(button)->retain()
	if image := fab_symbol(f.icon); image != nil do send(nil, button, "setImage:forState:", image, UI_CONTROL_STATE_NORMAL)
	if f.title != "" {
		ui_button_set_title(button, ns_string(f.title))
		send(nil, button, "setTitleColor:forState:", canvas_color({1, 1, 1, 1}), UI_CONTROL_STATE_NORMAL)
		// Material's 20pt either side of the content, and 8pt between the icon and the title.
		send(nil, button, "setContentEdgeInsets:", UI_Edge_Insets{0, 20, 0, 20})
		send(nil, button, "setTitleEdgeInsets:", UI_Edge_Insets{0, 8, 0, -8})
	}
	send(nil, button, "setTintColor:", canvas_color({1, 1, 1, 1}))
	fab_style(button, f.title != "", theme_palette().accent)
	ui_control_add_target(button, t, intrinsics.objc_find_selector("nvFab:"), UI_CONTROL_EVENT_TOUCH_UP_INSIDE)
	h.root = View(button)
	h.control = button
	h.target = t
}

// UIEdgeInsets: top, left, bottom, right.
@(private) UI_Edge_Insets :: struct { top, left, bottom, right: NS.Float }

@(private)
fab_clicked :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id) {
	h := objc_handle(self, Fab_Handle)
	context = h.ctx
	fab_notify(h)
}

// The items' tags are their indexes.
@(private)
_tabbar_init :: proc(h: ^Tabbar_Handle) {
	cls := objc_class(&tab_delegate_class, "NVTabBarDelegate", "NSObject", {
		{"tabBar:didSelectItem:", auto_cast tab_selected, "v@:@@"},
	}, {"UITabBarDelegate"})
	d := objc_own(objc_alloc_with_handle(cls, h))
	bar := objc_own(send(^UI_View, send(^UI_View, objc_class_object("UITabBar"), "alloc"), "initWithFrame:", NS.Rect{}))

	items := make([]^NS.Object, len(h.tabs), context.temp_allocator)
	for tab, i in h.tabs {
		image: ^UI_Image
		image = (^UI_Image)(apple_icon_image(tab.icon, nil, 25)) // UITabBarItem's 25 pt
		item := send(^NS.Object, objc_class_object("UITabBarItem"), "alloc")
		items[i] = send(^NS.Object, item, "initWithTitle:image:tag:", ns_string(tab.title), image, NS.Integer(i))
	}
	array := array_with_objects(raw_data(items), len(items)) // retains the items
	for item in items do send(nil, item, "release")
	send(nil, bar, "setItems:", array)
	send(nil, bar, "setDelegate:", d)
	objc_clear_delegate_on_dispose(bar)
	h.root = View(bar)
	h.control = bar
	h.target = d
	_tabbar_select(h)
}

@(private)
_tabbar_select :: proc(h: ^Tabbar_Handle) {
	bar := (^NS.Object)(h.control)
	items := send(^NS.Array, bar, "items")
	send(nil, bar, "setSelectedItem:", send(^NS.Object, items, "objectAtIndex:", NS.UInteger(h.selected)))
}

@(private)
tab_selected :: proc "c" (self: NS.id, _: NS.SEL, _: NS.id, item: NS.id) {
	h := objc_handle(self, Tabbar_Handle)
	context = h.ctx
	tabbar_notify(h, int(object_tag((^NS.Object)(item))))
}

// The overlay's children with their constraints, so overlay_place can swap them: the array grows in
// the scope it was made in at overlay_init (a later _overlay_place may run while another page's
// scope is current).
@(private) Apple_Overlay :: struct {
	children: [dynamic]Apple_Overlay_Child,
}

// Per axis: the edge (or center) equality, a fixed size, and for a `sizes` child the inequalities
// that keep it inside the overlay on both sides.
@(private) Apple_Overlay_Child :: struct {
	view:        ^NS.Object,
	constraints: [8]^Layout_Constraint, // active; held by the views, deactivated on a new place
	n:           int,
}

// A plain UIView with the base pinned to its edges.
@(private)
_overlay_init :: proc(h: ^Overlay_Handle) {
	alloc := send(^NS.Object, objc_class_object("UIView"), "alloc")
	root := objc_own(send(^NS.Object, alloc, "initWithFrame:", NS.Rect{}))
	base := (^NS.Object)(h.base)
	send(nil, base, "setTranslatesAutoresizingMaskIntoConstraints:", NS.BOOL(false))
	send(nil, root, "addSubview:", base) // retains it; the base's +1 belongs to its creator's scope
	layout_pin_edges(base, root)
	// No intrinsic size of its own: the base and the `sizes` children's inequalities push it out,
	// and this pulls it in to the largest of them.
	layout_anchor_constant(anchor_width(root), 0, LAYOUT_PRIORITY_FITTING)
	layout_anchor_constant(anchor_height(root), 0, LAYOUT_PRIORITY_FITTING)
	o := scope_new_in(Apple_Overlay)
	o.children = make([dynamic]Apple_Overlay_Child, scope_allocator(scope_current()))
	h.native = o
	h.root = View(root)
}

@(private)
_overlay_place :: proc(h: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool) {
	o := (^Apple_Overlay)(h.native)
	if add {
		v := (^NS.Object)(child)
		send(nil, v, "setTranslatesAutoresizingMaskIntoConstraints:", NS.BOOL(false))
		send(nil, (^NS.Object)(h.root), "addSubview:", v) // above the earlier ones
		append(&o.children, Apple_Overlay_Child{view = v})
	}
	c: ^Apple_Overlay_Child
	for &e in o.children do if e.view == (^NS.Object)(child) do c = &e
	if c == nil do return
	for k in c.constraints[:c.n] do send(nil, k, "setActive:", NS.BOOL(false))
	c.n = 0
	activate :: proc "c" (c: ^Apple_Overlay_Child, k: ^Layout_Constraint) {
		send(nil, k, "setActive:", NS.BOOL(true))
		c.constraints[c.n] = k
		c.n += 1
	}
	equal :: proc "c" (a, b: ^Layout_Anchor, constant: NS.Float) -> ^Layout_Constraint {
		return send(^Layout_Constraint, a, "constraintEqualToAnchor:constant:", b, constant)
	}
	sized :: proc "c" (a: ^Layout_Anchor, constant: NS.Float) -> ^Layout_Constraint {
		return send(^Layout_Constraint, a, "constraintEqualToConstant:", constant)
	}
	inside :: proc "c" (a, b: ^Layout_Anchor, constant: NS.Float) -> ^Layout_Constraint { // a >= b + constant
		return send(^Layout_Constraint, a, "constraintGreaterThanOrEqualToAnchor:constant:", b, constant)
	}
	v, root := c.view, (^NS.Object)(h.root)
	m := place.margin
	if place.sizes && place.h != .Fill {
		activate(c, inside(anchor_leading(v), anchor_leading(root), NS.Float(m.left)))
		activate(c, inside(anchor_trailing(root), anchor_trailing(v), NS.Float(m.right)))
	}
	if place.sizes && place.v != .Fill {
		activate(c, inside(anchor_top(v), anchor_top(root), NS.Float(m.top)))
		activate(c, inside(anchor_bottom(root), anchor_bottom(v), NS.Float(m.bottom)))
	}
	switch place.h {
	case .Start:  activate(c, equal(anchor_leading(v), anchor_leading(root), NS.Float(m.left)))
	case .End:    activate(c, equal(anchor_trailing(root), anchor_trailing(v), NS.Float(m.right)))
	case .Center: activate(c, equal(anchor_center_x(v), anchor_center_x(root), 0))
	case .Fill:
		activate(c, equal(anchor_leading(v), anchor_leading(root), NS.Float(m.left)))
		activate(c, equal(anchor_trailing(root), anchor_trailing(v), NS.Float(m.right)))
	}
	if place.h != .Fill && place.width > 0 do activate(c, sized(anchor_width(v), NS.Float(place.width)))
	switch place.v {
	case .Start:  activate(c, equal(anchor_top(v), anchor_top(root), NS.Float(m.top)))
	case .End:    activate(c, equal(anchor_bottom(root), anchor_bottom(v), NS.Float(m.bottom)))
	case .Center: activate(c, equal(anchor_center_y(v), anchor_center_y(root), 0))
	case .Fill:
		activate(c, equal(anchor_top(v), anchor_top(root), NS.Float(m.top)))
		activate(c, equal(anchor_bottom(root), anchor_bottom(v), NS.Float(m.bottom)))
	}
	if place.v != .Fill && place.height > 0 do activate(c, sized(anchor_height(v), NS.Float(place.height)))
}

// The scrim (`scrim_new`) is owned by the scope, black at 40% and reporting a tap.
@(private)
_overlay_scrim_init :: proc(h: ^Overlay_Handle) {
	scrim := scrim_new(h)
	send(nil, scrim, "setTranslatesAutoresizingMaskIntoConstraints:", NS.BOOL(false))
	send(nil, (^NS.Object)(h.root), "addSubview:", scrim)
	layout_pin_edges(scrim, (^NS.Object)(h.root))
	h.scrim = View(scrim)
}
