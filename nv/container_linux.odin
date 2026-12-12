#+build linux:default
#+private
package nv

// Linux container backend: a holder (node_linux.odin) that is the border box, its child placed by
// the core, decorated through CSS, since GTK has no API for a widget's background: background,
// border and radius, no padding (the core's). It clips its child to the rounded inside of the
// border (GTK 4's overflow, GTK 3's NvHolder draw). Containers that look the same share one class
// ("nv-k<N>", css_rules.odin) in the theme's provider, which reloads only for a new decoration: a
// provider per widget restyled the whole window at every add and remove. One that draws nothing
// gets no class. A tap row (on_tap) has a drag gesture, which has no double-click timeout: its begin
// presses, an update presses while inside, its end inside taps, "cancel" (a control inside claimed
// it) releases (GTK 3: on an event box around the holder, gx_tap_box, since a windowless widget
// gets no press); pressed, it moves to
// its ink's class, which is added with its own at creation, so a press reloads no CSS (after a theme
// switch the default ink's may be new once).

import "core:fmt"

// The classes by decoration; never removed (an app animating a Container's colour adds a rule per
// colour).
@(private = "file") g_container_rules: map[Container_Css]int

// Container_State.box on Linux: the class's index + 1, 0 for none.
@(private = "file")
container_class :: proc "contextless" (h: ^Container_State) -> int { return int(uintptr(h.box)) - 1 }

@(private)
_container_init :: proc(h: ^Container_State) {
	c := &h.container
	box := gx_holder_new()
	when NV_GTK != 3 {
		gtk_widget_set_overflow(box, .Hidden) // clips the child to the corners
	}
	g_object_set_data(box, "nv-container", h) // the holder reads the radius and border
	h.root = View(box)
	reload := false
	if c.on_tap != nil {
		h.root = View(gx_tap_box(box))
		g := gx_drag_gesture((^GtkWidget)(h.root))
		g_signal_connect(g, "drag-begin", rawptr(on_tap_begin), h)
		g_signal_connect(g, "drag-update", rawptr(on_tap_update), h)
		g_signal_connect(g, "drag-end", rawptr(on_tap_end), h)
		g_signal_connect(g, "cancel", rawptr(on_tap_cancel), h)
		h.pressed = true
		_, reload = container_rule(h)
		h.pressed = false
	}
	container_style(h, reload)
	if c.child != nil do gx_box_append(box, (^GtkWidget)(c.child))
}

@(private)
_container_update :: proc(h: ^Container_State, parts: Container_Parts) {
	if parts & {.Color, .Pressed} != {} do container_style(h) // the size is the core's
}

// The class index of h's look now (-1: none), and whether its rule is new.
@(private = "file")
container_rule :: proc(h: ^Container_State) -> (index: int, added: bool) {
	c := h.container
	c.color = container_fill(h)
	key, decorated := container_css_key(c)
	if !decorated do return -1, false
	found: bool
	index, found = g_container_rules[key]
	if found do return index, false
	index = len(g_container_rules)
	g_container_rules[key] = index
	container_css_rule(&g_theme_linux.rules, index, key)
	return index, true
}

// Moves the box to its decoration's class, adding the rule the first time the decoration appears.
@(private = "file")
container_style :: proc(h: ^Container_State, reload := false) {
	box := container_holder(h)
	old := container_class(h)
	index, added := container_rule(h)
	if added || reload do theme_css_reload()
	if index == old do return
	if old >= 0 do gx_remove_css_class(box, fmt.ctprintf("nv-k%d", old))
	if index >= 0 do gx_add_css_class(box, fmt.ctprintf("nv-k%d", index))
	h.box = rawptr(uintptr(index + 1))
}

// The holder: the root, or inside a GTK 3 tap row's event box.
@(private = "file")
container_holder :: proc "contextless" (h: ^Container_State) -> ^GtkWidget {
	return h.container.on_tap != nil ? gx_tap_holder((^GtkWidget)(h.root)) : (^GtkWidget)(h.root)
}

@(private = "file")
on_tap_begin :: proc "c" (_: ^GtkEventController, _, _: f64, h: ^Container_State) {
	context = h.ctx
	h.press_live = true
	container_press_notify(h, true)
}

// Pressed while the pointer is inside, as on the other platforms.
@(private = "file")
on_tap_update :: proc "c" (g: ^GtkEventController, dx, dy: f64, h: ^Container_State) {
	context = h.ctx
	if h.press_live do container_press_notify(h, tap_inside(g, dx, dy, h))
}

@(private = "file")
on_tap_end :: proc "c" (g: ^GtkEventController, dx, dy: f64, h: ^Container_State) {
	context = h.ctx
	live := h.press_live
	h.press_live = false
	container_press_notify(h, false)
	if live && tap_inside(g, dx, dy, h) do container_tap_notify(h)
}

@(private = "file")
on_tap_cancel :: proc "c" (_: ^GtkEventController, _: rawptr, h: ^Container_State) {
	context = h.ctx
	h.press_live = false
	container_press_notify(h, false)
}

@(private = "file")
tap_inside :: proc "contextless" (g: ^GtkEventController, dx, dy: f64, h: ^Container_State) -> bool {
	x, y: f64
	gtk_gesture_drag_get_start_point(g, &x, &y)
	x += dx
	y += dy
	box := (^GtkWidget)(h.root)
	return x >= 0 && y >= 0 && x < f64(gx_widget_width(box)) && y < f64(gx_widget_height(box))
}
