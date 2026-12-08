#+build linux:default
#+private
package nv

// Linux scaffold backend: the overlay is the core's (gx_core_overlay_new: a holder on GTK 4, a
// GtkOverlay on GTK 3; children at the core's frames), the scrim a "nv-scrim" widget
// with a press gesture (gx_scrim_new, gx_on_press), the FAB a GtkButton with the "nv-fab" class (app_linux.odin; the accent from
// theme_linux.odin), the tab bar a homogeneous box of grouped, flat toggle buttons (GTK 3: radio
// buttons drawn as buttons), and the timer
// g_timeout_add. The parents own the widgets, as everywhere in this backend.

import "core:strings"

@(private)
_view_set_hidden :: proc(v: View, hidden: bool) {
	gtk_widget_set_visible((^GtkWidget)(v), !hidden)
}

@(private)
_view_set_enabled :: proc(v: View, enabled: bool) {
	gtk_widget_set_sensitive((^GtkWidget)(v), gboolean(enabled))
}

@(private)
_overlay_init :: proc(h: ^Overlay_Handle) {
	h.root = View(gx_core_overlay_new((^GtkWidget)(h.base)))
}

// The core places the children; `add` puts one on top.
@(private)
_overlay_place :: proc(h: ^Overlay_Handle, child: View, _: Overlay_Place, add: bool) {
	if add do gx_core_overlay_add((^GtkWidget)(h.root), (^GtkWidget)(child))
}

@(private)
_overlay_scrim_init :: proc(h: ^Overlay_Handle) {
	scrim := gx_scrim_new()
	gx_add_css_class(scrim, "nv-scrim")
	gx_on_press(scrim, rawptr(on_scrim_pressed), h)
	gx_core_overlay_add((^GtkWidget)(h.root), scrim) // the core makes it fill the overlay
	h.scrim = View(scrim)
}

@(private)
on_scrim_pressed :: proc "c" (_: ^GtkEventController, _: i32, _, _: f64, user: gpointer) {
	h := (^Overlay_Handle)(user)
	context = h.ctx
	overlay_scrim_notify(h)
}

@(private)
_fab_init :: proc(h: ^Fab_Handle) {
	f := &h.fab
	icon := gtk_icon_names[f.icon]
	b: ^GtkWidget
	if f.title == "" && icon == "" do icon = gtk_icon_names[.Add] // no image for it here
	if f.title == "" {
		b = gx_button_new()
		gx_button_set_child(b, fab_icon(icon))
	} else {
		b = gx_button_new()
		gx_add_css_class(b, "nv-extended")
		box := gx_box_new(.Horizontal, 8)
		if icon != "" do gx_box_append(box, fab_icon(icon))
		gx_box_append(box, gx_label_new(strings.clone_to_cstring(f.title, context.temp_allocator)))
		gtk_widget_set_halign(box, .Center)
		gx_button_set_child(b, box)
	}
	gx_add_css_class(b, "nv-fab")
	g_signal_connect(b, "clicked", rawptr(on_fab_clicked), h)
	h.root = View(b)
	h.control = b
}

@(private)
fab_icon :: proc(name: cstring) -> ^GtkWidget {
	img := gx_image_new_from_icon_name(name)
	gx_image_set_pixel_size(img, 24)
	return img
}

@(private)
on_fab_clicked :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Fab_Handle)(user)
	context = h.ctx
	fab_notify(h)
}

// The tab buttons, in tab order (Tabbar_Handle.items, in the scope's arena).
@(private)
_tabbar_init :: proc(h: ^Tabbar_Handle) {
	bar := gx_box_new(.Horizontal, 0)
	gtk_box_set_homogeneous(bar, true)
	gx_add_css_class(bar, "nv-tabbar")
	buttons := make([]^GtkWidget, len(h.tabs), scope_allocator(scope_current()))
	for t, i in h.tabs {
		b := gx_tab_button_new(i > 0 ? buttons[0] : nil)
		gx_add_css_class(b, "flat")
		box := gx_box_new(.Vertical, 2)
		if icon := gtk_icon_names[t.icon]; icon != "" {
			img := gx_image_new_from_icon_name(icon)
			gx_image_set_pixel_size(img, 20)
			gx_box_append(box, img)
		}
		gx_box_append(box, gx_label_new(strings.clone_to_cstring(t.title, context.temp_allocator)))
		gx_button_set_child(b, box)
		gtk_toggle_button_set_active(b, i == h.selected) // before the signal: no report
		g_signal_connect(b, "toggled", rawptr(on_tab_toggled), h)
		gx_box_append(bar, b)
		buttons[i] = b
	}
	h.items = raw_data(buttons)
	h.root = View(bar)
	h.control = bar
}

@(private)
_tabbar_select :: proc(h: ^Tabbar_Handle) {
	buttons := ([^]^GtkWidget)(h.items)
	gtk_toggle_button_set_active(buttons[h.selected], true) // "toggled" reports the tab already selected: ignored
}

// Both the button turned off and the one turned on report; only the active one counts.
@(private)
on_tab_toggled :: proc "c" (b: ^GtkWidget, user: gpointer) {
	h := (^Tabbar_Handle)(user)
	context = h.ctx
	if !gtk_toggle_button_get_active(b) do return
	buttons := ([^]^GtkWidget)(h.items)
	for i in 0..<len(h.tabs) do if buttons[i] == b {
		tabbar_notify(h, i)
		return
	}
}

@(private)
_post_delayed :: proc(ms: int, t: ^Timer) {
	g_timeout_add(guint(max(ms, 0)), timer_source, t)
}

// Thread-safe: it attaches to the default main context from any thread. At the paint's priority,
// so posts and frames share each loop iteration: at g_idle_add's (below it) a canvas redrawing
// every frame starves them.
@(private)
_post_timer :: proc(t: ^Timer) {
	g_idle_add_full(GDK_PRIORITY_REDRAW, timer_source, t, nil)
}

@(private)
timer_source :: proc "c" (data: gpointer) -> gboolean {
	timer_fire((^Timer)(data))
	return G_SOURCE_REMOVE
}
