#+build linux:default
#+private
package nv

// GTK 3.24's bindings and side of the gx_* procs (gtk.odin; gtk4_linux.odin has the same names for
// GTK 4), plus the runtime subclasses that stand in for what GTK 3 lacks:
// - NvHolder (a GtkFixed) for GTK 4's GtkCustomLayout and gtk_widget_set_overflow: the core's
//   holder (node_linux.odin), which also draws a Container's CSS background and border and clips
//   its child to the rounded padding box.
// Their vfuncs are written into the class structs through Gtk3_Widget_Class, whose offsets are
// GTK 3's frozen ABI (checked against 3.24's headers).
//
// What GTK 3 does differently, everywhere: a new widget is hidden until shown (the gx_ constructors
// show what they make; never gtk_widget_show_all, which would show what view_set_hidden hid), a
// widget does not own its gestures (gx_on_press hands the gesture to the widget as object data),
// and CSS providers go on the screen.

import "core:strings"

_ :: strings

when NV_GTK == 3 {

foreign import gtk3 "system:gtk-3"
foreign import gdk3 "system:gdk-3"
foreign import pixbuf3 "system:gdk_pixbuf-2.0"
foreign import gobj3 "system:gobject-2.0"
foreign import cairo3 "system:cairo"
foreign import pango3 "system:pango-1.0"

GdkEvent :: struct {}

// GdkEventWindowState (gdkevents.h); new_window_state and changed_mask are GdkWindowState bits.
GdkEventWindowState :: struct {
	type:             i32,
	window:           rawptr,
	send_event:       i8,
	changed_mask:     u32,
	new_window_state: u32,
}
#assert(offset_of(GdkEventWindowState, changed_mask) == 20)

GDK_WINDOW_STATE_FULLSCREEN :: u32(1 << 4)
GTK_ICON_SIZE_BUTTON        :: i32(4)
GDK_SELECTION_CLIPBOARD     :: rawptr(uintptr(69))

// GdkEventMask bits the canvas asks for (gdktypes.h).
GDK_POINTER_MOTION_MASK   :: i32(1 << 2)
GDK_BUTTON_MOTION_MASK    :: i32(1 << 4)
GDK_LEAVE_NOTIFY_MASK     :: i32(1 << 13)
GDK_BUTTON_PRESS_MASK     :: i32(1 << 8)
GDK_BUTTON_RELEASE_MASK   :: i32(1 << 9)
GDK_SCROLL_MASK           :: i32(1 << 21)
GDK_TOUCH_MASK            :: i32(1 << 22)
GDK_SMOOTH_SCROLL_MASK    :: i32(1 << 23)
GDK_TOUCHPAD_GESTURE_MASK :: i32(1 << 24)
GDK_KEY_PRESS_MASK        :: i32(1 << 10)
GDK_KEY_RELEASE_MASK      :: i32(1 << 11)
GDK_FOCUS_CHANGE_MASK     :: i32(1 << 14)

// GdkInputSource
GDK_SOURCE_TOUCHPAD   :: i32(6)
GDK_SOURCE_TRACKPOINT :: i32(7)

// The head of GtkWidgetClass up to the size vfuncs (gtkwidget.h, 64-bit).
Gtk3_Widget_Class :: struct {
	_:                              [136]u8, // GObjectClass
	activate_signal:                u32,
	_:                              [9]rawptr, // dispatch_child_properties_changed .. hide_all
	size_allocate:                  proc "c" (w: ^GtkWidget, a: ^GdkRectangle),
	_:                              [8]rawptr, // state_changed .. compute_expand
	draw:                           proc "c" (w: ^GtkWidget, cr: ^cairo_t) -> gboolean,
	get_request_mode:               proc "c" (w: ^GtkWidget) -> i32,
	get_preferred_height:           proc "c" (w: ^GtkWidget, minimum, natural: ^i32),
	get_preferred_width_for_height: proc "c" (w: ^GtkWidget, height: i32, minimum, natural: ^i32),
	get_preferred_width:            proc "c" (w: ^GtkWidget, minimum, natural: ^i32),
	get_preferred_height_for_width: proc "c" (w: ^GtkWidget, width: i32, minimum, natural: ^i32),
}
#assert(offset_of(Gtk3_Widget_Class, size_allocate) == 216)
#assert(offset_of(Gtk3_Widget_Class, draw) == 288)
#assert(offset_of(Gtk3_Widget_Class, get_preferred_height) == 304)
#assert(offset_of(Gtk3_Widget_Class, get_preferred_width) == 320)
#assert(offset_of(Gtk3_Widget_Class, get_preferred_height_for_width) == 328)

GTK_SIZE_REQUEST_CONSTANT_SIZE :: i32(2)

@(default_calling_convention="c")
foreign gtk3 {
	gtk_container_add            :: proc(container, widget: ^GtkWidget) ---
	gtk_widget_get_window        :: proc(widget: ^GtkWidget) -> rawptr --- // GdkWindow*, nil until realized
	gtk_container_remove         :: proc(container, widget: ^GtkWidget) ---
	gtk_container_foreach        :: proc(container: ^GtkWidget, callback: proc "c" (w: ^GtkWidget, data: rawptr), data: rawptr) ---
	gtk_container_propagate_draw :: proc(container, child: ^GtkWidget, cr: ^cairo_t) ---
	gtk_box_pack_start           :: proc(box, child: ^GtkWidget, expand, fill: gboolean, padding: guint) ---
	gtk_box_reorder_child        :: proc(box, child: ^GtkWidget, position: i32) ---
	gtk_bin_get_child            :: proc(bin: ^GtkWidget) -> ^GtkWidget ---
	gtk_bin_get_type             :: proc() -> GType ---
	gtk_box_get_type             :: proc() -> GType ---
	gtk_overlay_get_type         :: proc() -> GType ---
	gtk_label_get_type           :: proc() -> GType ---
	gtk_drawing_area_get_type    :: proc() -> GType ---
	gtk_fixed_get_type           :: proc() -> GType ---
	gtk_overlay_set_overlay_pass_through :: proc(overlay, widget: ^GtkWidget, pass_through: gboolean) ---

	gtk_widget_show                  :: proc(widget: ^GtkWidget) ---
	gtk_widget_get_visible           :: proc(widget: ^GtkWidget) -> gboolean ---
	gtk_widget_get_style_context     :: proc(widget: ^GtkWidget) -> rawptr ---
	gtk_widget_get_allocated_width   :: proc(widget: ^GtkWidget) -> i32 ---
	gtk_widget_get_scale_factor      :: proc(widget: ^GtkWidget) -> i32 ---
	gtk_widget_get_allocated_height  :: proc(widget: ^GtkWidget) -> i32 ---
	gtk_widget_get_preferred_width   :: proc(widget: ^GtkWidget, minimum, natural: ^i32) ---
	gtk_widget_get_preferred_height  :: proc(widget: ^GtkWidget, minimum, natural: ^i32) ---
	gtk_widget_get_preferred_height_for_width :: proc(widget: ^GtkWidget, width: i32, minimum, natural: ^i32) ---
	gtk_widget_get_preferred_width_for_height :: proc(widget: ^GtkWidget, height: i32, minimum, natural: ^i32) ---
	gtk_widget_size_allocate         :: proc(widget: ^GtkWidget, allocation: ^GdkRectangle) ---
	gtk_widget_set_allocation        :: proc(widget: ^GtkWidget, allocation: ^GdkRectangle) ---
	gtk_widget_set_clip              :: proc(widget: ^GtkWidget, clip: ^GdkRectangle) ---
	gtk_widget_queue_resize          :: proc(widget: ^GtkWidget) ---
	gtk_widget_add_events            :: proc(widget: ^GtkWidget, events: i32) ---
	gtk_widget_set_can_focus         :: proc(widget: ^GtkWidget, can_focus: gboolean) ---
	gtk_widget_style_get             :: proc(widget: ^GtkWidget, first_property_name: cstring, #c_vararg args: ..any) ---

	gtk_style_context_add_class                 :: proc(ctx: rawptr, class_name: cstring) ---
	gtk_style_context_remove_class              :: proc(ctx: rawptr, class_name: cstring) ---
	gtk_style_context_add_provider_for_screen   :: proc(screen: rawptr, provider: gpointer, priority: guint) ---
	gtk_style_context_remove_provider_for_screen :: proc(screen: rawptr, provider: gpointer) ---
	gtk_css_provider_load_from_data :: proc(provider: ^GtkCssProvider, data: cstring, length: int, error: ^^GError) -> gboolean ---
	gtk_render_background :: proc(ctx: rawptr, cr: ^cairo_t, x, y, width, height: f64) ---
	gtk_render_frame      :: proc(ctx: rawptr, cr: ^cairo_t, x, y, width, height: f64) ---

	gtk_window_get_focus :: proc(window: ^GtkWidget) -> ^GtkWidget ---
	gtk_window_set_focus :: proc(window, focus: ^GtkWidget) ---
	gtk_window_get_size  :: proc(window: ^GtkWidget, width, height: ^i32) ---

	gtk_header_bar_set_show_close_button :: proc(bar: ^GtkWidget, setting: gboolean) ---
	gtk_header_bar_set_title             :: proc(bar: ^GtkWidget, title: cstring) ---
	gtk_header_bar_set_has_subtitle      :: proc(bar: ^GtkWidget, setting: gboolean) ---

	gtk_icon_theme_get_default        :: proc() -> rawptr ---
	gtk_icon_theme_append_search_path :: proc(theme: rawptr, path: cstring) ---
	gtk_button_new_from_icon_name     :: proc(icon_name: cstring, size: i32) -> ^GtkWidget ---
	gtk_image_new_from_icon_name      :: proc(icon_name: cstring, size: i32) -> ^GtkWidget ---
	gtk_icon_theme_load_icon          :: proc(theme: rawptr, icon_name: cstring, size: i32, flags: u32, error: ^^GError) -> rawptr ---
	gtk_style_context_get_state       :: proc(ctx: rawptr) -> u32 ---
	gtk_style_context_get_color       :: proc(ctx: rawptr, state: u32, color: ^GdkRGBA3) ---
	gtk_radio_button_new              :: proc(group: rawptr) -> ^GtkWidget ---
	gtk_radio_button_new_from_widget  :: proc(group_member: ^GtkWidget) -> ^GtkWidget ---
	gtk_radio_button_new_with_label_from_widget :: proc(group_member: ^GtkWidget, label: cstring) -> ^GtkWidget ---
	gtk_toggle_button_set_mode        :: proc(button: ^GtkWidget, draw_indicator: gboolean) ---
	gtk_event_box_new                 :: proc() -> ^GtkWidget ---
	gtk_event_box_set_visible_window  :: proc(box: ^GtkWidget, visible: gboolean) ---

	gtk_gesture_multi_press_new :: proc(widget: ^GtkWidget) -> ^GtkEventController ---
	gtk_gesture_single_get_current_sequence :: proc(gesture: ^GtkEventController) -> rawptr ---
	gtk_gesture_get_last_event  :: proc(gesture: ^GtkEventController, sequence: rawptr) -> rawptr ---
	gtk_get_event_widget        :: proc(event: rawptr) -> ^GtkWidget ---
	gtk_gesture_drag_new        :: proc(widget: ^GtkWidget) -> ^GtkEventController ---
	gtk_gesture_zoom_new        :: proc(widget: ^GtkWidget) -> ^GtkEventController ---
	gtk_gesture_rotate_new      :: proc(widget: ^GtkWidget) -> ^GtkEventController ---
	gtk_get_current_event_state :: proc(state: ^u32) -> gboolean ---

	gtk_label_set_line_wrap      :: proc(label: ^GtkWidget, wrap: gboolean) ---
	gtk_label_set_line_wrap_mode :: proc(label: ^GtkWidget, mode: i32) ---

	gtk_entry_get_text :: proc(entry: ^GtkWidget) -> cstring ---
	gtk_entry_set_text :: proc(entry: ^GtkWidget, text: cstring) ---

	gtk_file_filter_add_pattern :: proc(filter: rawptr, pattern: cstring) ---
	gtk_file_chooser_set_do_overwrite_confirmation :: proc(chooser: rawptr, confirm: gboolean) ---
	gtk_show_uri_on_window :: proc(parent: ^GtkWidget, uri: cstring, timestamp: u32, error: ^^GError) -> gboolean ---
	gtk_clipboard_get      :: proc(selection: rawptr) -> rawptr ---
	gtk_clipboard_set_text :: proc(clipboard: rawptr, text: cstring, len: i32) ---

	gtk_scrolled_window_new        :: proc(hadjustment, vadjustment: rawptr) -> ^GtkWidget ---
	gtk_scrolled_window_set_policy :: proc(scrolled_window: ^GtkWidget, hscrollbar_policy, vscrollbar_policy: i32) ---
	gtk_viewport_new               :: proc(hadjustment, vadjustment: rawptr) -> ^GtkWidget ---
	gtk_layout_new                 :: proc(hadjustment, vadjustment: rawptr) -> ^GtkWidget ---
	gtk_layout_put                 :: proc(layout, child: ^GtkWidget, x, y: i32) ---
	gtk_layout_set_size            :: proc(layout: ^GtkWidget, width, height: guint) ---
	gtk_viewport_set_shadow_type   :: proc(viewport: ^GtkWidget, type: i32) ---

	gtk_tree_view_new_with_model      :: proc(model: rawptr) -> ^GtkWidget ---
	gtk_tree_view_set_model           :: proc(tree: ^GtkWidget, model: rawptr) ---
	gtk_tree_view_set_headers_visible :: proc(tree: ^GtkWidget, visible: gboolean) ---
	gtk_tree_view_set_enable_search   :: proc(tree: ^GtkWidget, enable: gboolean) ---
	gtk_tree_view_set_fixed_height_mode :: proc(tree: ^GtkWidget, enable: gboolean) ---
	gtk_tree_view_append_column       :: proc(tree: ^GtkWidget, column: rawptr) -> i32 ---
	gtk_tree_view_get_selection       :: proc(tree: ^GtkWidget) -> rawptr ---
	gtk_tree_view_set_cursor          :: proc(tree: ^GtkWidget, path: rawptr, focus_column: rawptr, start_editing: gboolean) ---
	gtk_tree_view_get_cursor          :: proc(tree: ^GtkWidget, path: ^rawptr, focus_column: ^rawptr) ---
	gtk_tree_view_get_visible_range   :: proc(tree: ^GtkWidget, start_path, end_path: ^rawptr) -> gboolean ---
	gtk_tree_selection_set_mode       :: proc(selection: rawptr, mode: i32) ---
	gtk_tree_selection_get_selected   :: proc(selection: rawptr, model: ^rawptr, iter: ^GtkTreeIter) -> gboolean ---
	gtk_tree_selection_unselect_all   :: proc(selection: rawptr) ---
	gtk_tree_view_column_new_with_area :: proc(area: rawptr) -> rawptr ---
	gtk_tree_view_column_set_sizing   :: proc(column: rawptr, type: i32) ---
	gtk_tree_view_column_set_expand   :: proc(column: rawptr, expand: gboolean) ---
	gtk_tree_view_column_set_cell_data_func :: proc(column: rawptr, cell: rawptr, func: rawptr, data: rawptr, destroy: rawptr) ---
	gtk_cell_area_box_new             :: proc() -> rawptr ---
	gtk_cell_area_box_pack_start      :: proc(box: rawptr, renderer: rawptr, expand, align, fixed: gboolean) ---
	gtk_cell_area_box_set_spacing     :: proc(box: rawptr, spacing: i32) ---
	gtk_orientable_set_orientation    :: proc(orientable: rawptr, orientation: GtkOrientation) ---
	gtk_cell_renderer_text_new        :: proc() -> rawptr ---
	gtk_cell_renderer_set_fixed_size  :: proc(cell: rawptr, width, height: i32) ---
	gtk_cell_renderer_set_padding     :: proc(cell: rawptr, xpad, ypad: i32) ---
	gtk_cell_renderer_set_alignment   :: proc(cell: rawptr, xalign, yalign: f32) ---
	gtk_tree_path_new                 :: proc() -> rawptr ---
	gtk_tree_path_append_index        :: proc(path: rawptr, index: i32) ---
	gtk_tree_path_get_depth           :: proc(path: rawptr) -> i32 ---
	gtk_tree_path_get_indices         :: proc(path: rawptr) -> [^]i32 ---
	gtk_tree_path_free                :: proc(path: rawptr) ---
	gtk_tree_model_get_type           :: proc() -> GType ---
	gtk_tree_model_row_inserted       :: proc(model: rawptr, path: rawptr, iter: ^GtkTreeIter) ---
	gtk_tree_model_row_deleted        :: proc(model: rawptr, path: rawptr) ---

	gtk_widget_destroy                 :: proc(widget: ^GtkWidget) ---
	gtk_combo_box_text_new             :: proc() -> ^GtkWidget ---
	gtk_combo_box_get_popup_accessible :: proc(combo_box: ^GtkWidget) -> rawptr --- // AtkObject*
	gtk_accessible_get_widget          :: proc(accessible: rawptr) -> ^GtkWidget ---
	gtk_combo_box_text_append_text     :: proc(combo_box: ^GtkWidget, text: cstring) ---
	gtk_combo_box_text_remove_all      :: proc(combo_box: ^GtkWidget) ---
	gtk_combo_box_set_active           :: proc(combo_box: ^GtkWidget, index: i32) ---
	gtk_combo_box_get_active           :: proc(combo_box: ^GtkWidget) -> i32 ---
	gtk_popover_new                    :: proc(relative_to: ^GtkWidget) -> ^GtkWidget ---
	gtk_scrolled_window_set_shadow_type :: proc(scrolled_window: ^GtkWidget, type: i32) ---
	gtk_text_view_add_child_in_window  :: proc(text_view: ^GtkWidget, child: ^GtkWidget, which_window: i32, xpos, ypos: i32) ---
}

@(default_calling_convention="c")
foreign gdk3 {
	gdk_screen_get_default         :: proc() -> rawptr ---
	gdk_event_get_scroll_deltas    :: proc(event: ^GdkEvent, dx, dy: ^f64) -> gboolean ---
	gdk_event_get_keyval           :: proc(event: ^GdkEvent, keyval: ^u32) -> gboolean ---
	gdk_event_get_event_type       :: proc(event: ^GdkEvent) -> i32 ---
	gdk_event_get_scroll_direction :: proc(event: ^GdkEvent, direction: ^i32) -> gboolean ---
	gdk_event_get_coords           :: proc(event: ^GdkEvent, x, y: ^f64) -> gboolean ---
	gdk_event_get_state            :: proc(event: ^GdkEvent, state: ^u32) -> gboolean ---
	gdk_event_get_source_device    :: proc(event: ^GdkEvent) -> rawptr ---
	gdk_device_get_source          :: proc(device: rawptr) -> i32 ---
	gdk_cursor_new_from_name       :: proc(display: ^GdkDisplay, name: cstring) -> rawptr ---
	gdk_window_set_cursor          :: proc(window: rawptr, cursor: rawptr) --- // nil: the parent's
	gdk_cairo_set_source_pixbuf    :: proc(cr: ^cairo_t, pixbuf: rawptr, x, y: f64) ---
}

@(default_calling_convention="c")
foreign pixbuf3 {
	gdk_pixbuf_loader_new        :: proc() -> rawptr ---
	gdk_pixbuf_loader_write      :: proc(loader: rawptr, buf: [^]u8, count: uint, error: ^^GError) -> gboolean ---
	gdk_pixbuf_loader_close      :: proc(loader: rawptr, error: ^^GError) -> gboolean ---
	gdk_pixbuf_loader_get_pixbuf :: proc(loader: rawptr) -> rawptr --- // the loader's
	gdk_pixbuf_get_width         :: proc(pixbuf: rawptr) -> i32 ---
	gdk_pixbuf_get_height        :: proc(pixbuf: rawptr) -> i32 ---
}

@(default_calling_convention="c")
foreign gobj3 {
	g_object_set_data_full    :: proc(object: gpointer, key: cstring, data: gpointer, destroy: rawptr) ---
	g_type_name_from_instance :: proc(instance: gpointer) -> cstring ---
	g_value_init              :: proc(value: rawptr, type: GType) -> rawptr ---
}

@(default_calling_convention="c")
foreign cairo3 {
	cairo_paint        :: proc(cr: ^cairo_t) ---
	cairo_new_sub_path :: proc(cr: ^cairo_t) ---
	cairo_curve_to     :: proc(cr: ^cairo_t, x1, y1, x2, y2, x3, y3: f64) ---
}

@(default_calling_convention="c")
foreign pango3 {
	pango_attr_scale_new            :: proc(scale: f64) -> ^PangoAttribute ---
	pango_attr_foreground_new       :: proc(red, green, blue: u16) -> ^PangoAttribute ---
	pango_attr_foreground_alpha_new :: proc(alpha: u16) -> ^PangoAttribute ---
}

// ---- constructors: each shows what it makes ----

gx_show :: #force_inline proc "contextless" (w: ^GtkWidget) { gtk_widget_show(w) }

@(private = "file")
shown :: #force_inline proc "contextless" (w: ^GtkWidget) -> ^GtkWidget {
	gtk_widget_show(w)
	return w
}

gx_box_new :: proc "contextless" (o: GtkOrientation, spacing: i32) -> ^GtkWidget { return shown(gtk_box_new(o, spacing)) }
gx_label_new :: proc "contextless" (text: cstring) -> ^GtkWidget { return shown(gtk_label_new(text)) }
gx_button_new :: proc "contextless" () -> ^GtkWidget { return shown(gtk_button_new()) }
gx_button_new_with_label :: proc "contextless" (text: cstring) -> ^GtkWidget { return shown(gtk_button_new_with_label(text)) }
gx_button_new_from_icon_name :: proc "contextless" (name: cstring) -> ^GtkWidget {
	if d := icon_fallback_path(name); d != nil {
		b := shown(gtk_button_new())
		gx_add_css_class(b, "image-button")
		gtk_container_add(b, icon_area_new(d))
		return b
	}
	return shown(gtk_button_new_from_icon_name(name, GTK_ICON_SIZE_BUTTON))
}
gx_image_new_from_icon_name :: proc "contextless" (name: cstring) -> ^GtkWidget {
	if d := icon_fallback_path(name); d != nil do return icon_area_new(d)
	return shown(gtk_image_new_from_icon_name(name, GTK_ICON_SIZE_BUTTON))
}
gx_image_set_pixel_size :: proc "contextless" (img: ^GtkWidget, size: i32) {
	if g_object_get_data(img, "nv-icon-path") != nil do gtk_widget_set_size_request(img, size, size)
	else do gtk_image_set_pixel_size(img, size)
}

GdkRGBA3 :: struct { r, g, b, a: f64 }

// Icons the theme can't load (a board without gdk-pixbuf's SVG loader: no symbolic icon loads)
// are drawn from Material's path (svg_path.odin) in the widget's colour.
@(private = "file") icon_back_path := MATERIAL_BACK_PATH

@(private = "file")
icon_fallback_path :: proc "contextless" (name: cstring) -> ^string {
	d: ^string
	if name == "go-previous-symbolic" {
		d = &icon_back_path
	} else {
		for n, i in gtk_icon_names do if n != "" && n == name { d = &material_icon_paths[i]; break }
	}
	if d == nil || d^ == "" do return nil
	err: ^GError
	pb := gtk_icon_theme_load_icon(gtk_icon_theme_get_default(), name, 16, 0, &err)
	if err != nil do g_error_free(err)
	if pb == nil do return d
	g_object_unref(pb)
	return nil
}

@(private = "file")
icon_area_new :: proc "contextless" (d: ^string) -> ^GtkWidget {
	area := shown(gtk_drawing_area_new())
	gtk_widget_set_size_request(area, 16, 16)
	gtk_widget_set_halign(area, .Center)
	gtk_widget_set_valign(area, .Center)
	g_object_set_data(area, "nv-icon-path", d)
	g_signal_connect(area, "draw", rawptr(on_icon_draw), d)
	return area
}

@(private = "file")
on_icon_draw :: proc "c" (area: ^GtkWidget, cr: ^cairo_t, user: gpointer) -> gboolean {
	context = g_linux.ctx
	style := gtk_widget_get_style_context(area)
	c: GdkRGBA3
	gtk_style_context_get_color(style, gtk_style_context_get_state(style), &c)
	w, h := f64(gtk_widget_get_allocated_width(area)), f64(gtk_widget_get_allocated_height(area))
	k := min(w, h) / 24
	cairo_save(cr)
	cairo_translate(cr, (w - 24 * k) / 2, (h - 24 * k) / 2)
	cairo_scale(cr, k, k)
	cairo_new_path(cr)
	svg_path_replay((^string)(user)^, {
		user = cr,
		move_to = proc(u: rawptr, x, y: f32) { cairo_move_to((^cairo_t)(u), f64(x), f64(y)) },
		line_to = proc(u: rawptr, x, y: f32) { cairo_line_to((^cairo_t)(u), f64(x), f64(y)) },
		cubic_to = proc(u: rawptr, c1x, c1y, c2x, c2y, x, y: f32) { cairo_curve_to((^cairo_t)(u), f64(c1x), f64(c1y), f64(c2x), f64(c2y), f64(x), f64(y)) },
		close = proc(u: rawptr) { cairo_close_path((^cairo_t)(u)) },
	})
	cairo_set_source_rgba(cr, c.r, c.g, c.b, c.a)
	cairo_fill(cr)
	cairo_restore(cr)
	return false
}
gx_entry_new :: proc "contextless" () -> ^GtkWidget { return shown(gtk_entry_new()) }
gx_stack_new :: proc "contextless" () -> ^GtkWidget { return shown(gtk_stack_new()) }
gx_overlay_new :: proc "contextless" () -> ^GtkWidget { return shown(gtk_overlay_new()) }

// GTK 3's header bar shows no window buttons by default, and reserves a subtitle line.
gx_header_bar_new :: proc "contextless" () -> ^GtkWidget {
	bar := gtk_header_bar_new()
	gtk_header_bar_set_show_close_button(bar, true)
	gtk_header_bar_set_has_subtitle(bar, false)
	return shown(bar)
}

gx_holder_new :: proc "contextless" () -> ^GtkWidget { return shown((^GtkWidget)(g_object_new(nv_holder_type(), nil))) }

// The core's overlay over `base` (on_overlay_position); gx_core_overlay_add puts a child on top.
gx_core_overlay_new :: proc "contextless" (base: ^GtkWidget) -> ^GtkWidget {
	o := shown(gtk_overlay_new())
	gtk_container_add(o, base)
	g_signal_connect(o, "get-child-position", rawptr(on_overlay_position), nil)
	return o
}

// A label lets the pointer through, as GTK 4's windowless one does (a tap row's).
gx_core_overlay_add :: proc "contextless" (overlay, child: ^GtkWidget) {
	gtk_overlay_add_overlay(overlay, child)
	if g_object_get_data(child, NV_NO_TARGET) != nil || bool(g_type_check_instance_is_a(child, gtk_label_get_type())) {
		gtk_overlay_set_overlay_pass_through(overlay, child, true)
	}
}

// A GtkEventBox: a plain box has no window of its own, so it never sees a press.
gx_scrim_new :: proc "contextless" () -> ^GtkWidget { return shown(gtk_event_box_new()) }

// A tap row's press target around its holder: a GtkEventBox whose input-only window is under the
// child's, so a button inside keeps its clicks.
gx_tap_box :: proc "contextless" (holder: ^GtkWidget) -> ^GtkWidget {
	box := shown(gtk_event_box_new())
	gtk_event_box_set_visible_window(box, false)
	gtk_container_add(box, holder)
	return box
}

gx_tap_holder :: proc "contextless" (box: ^GtkWidget) -> ^GtkWidget { return gtk_bin_get_child(box) }

// Radio buttons drawn as buttons (CSS `button.radio`, :checked when active). A lone active radio
// button refuses to turn off, so the group always has one.
gx_tab_button_new :: proc "contextless" (group: ^GtkWidget) -> ^GtkWidget {
	b := group != nil ? gtk_radio_button_new_from_widget(group) : gtk_radio_button_new(nil)
	gtk_toggle_button_set_mode(b, false)
	return shown(b)
}

// ---- children ----

gx_box_append :: proc "contextless" (box, child: ^GtkWidget) { gtk_container_add(box, child) }
gx_box_prepend :: proc "contextless" (box, child: ^GtkWidget) {
	gtk_box_pack_start(box, child, false, true, 0)
	gtk_box_reorder_child(box, child, 0)
}
gx_box_remove :: proc "contextless" (box, child: ^GtkWidget) { gtk_container_remove(box, child) }
gx_window_set_child :: proc "contextless" (window, child: ^GtkWidget) { gtk_container_add(window, child) }
gx_overlay_set_child :: proc "contextless" (overlay, child: ^GtkWidget) { gtk_container_add(overlay, child) }
gx_overlay_remove :: proc "contextless" (overlay, child: ^GtkWidget) { gtk_container_remove(overlay, child) }
gx_button_set_child :: proc "contextless" (button, child: ^GtkWidget) { gtk_container_add(button, child) }
gx_stack_add :: proc "contextless" (stack, child: ^GtkWidget) { gtk_container_add(stack, child) }
gx_stack_remove :: proc "contextless" (stack, child: ^GtkWidget) { gtk_container_remove(stack, child) }
gx_header_bar_remove :: proc "contextless" (bar, child: ^GtkWidget) { gtk_container_remove(bar, child) }

// ---- style ----

gx_add_css_class :: proc "contextless" (w: ^GtkWidget, class: cstring) {
	gtk_style_context_add_class(gtk_widget_get_style_context(w), class)
}
gx_remove_css_class :: proc "contextless" (w: ^GtkWidget, class: cstring) {
	gtk_style_context_remove_class(gtk_widget_get_style_context(w), class)
}
gx_css_load :: proc "contextless" (p: ^GtkCssProvider, css: cstring) {
	err: ^GError
	gtk_css_provider_load_from_data(p, css, -1, &err)
	if err != nil do g_error_free(err) // GTK printed the parse error
}
gx_css_provider_add :: proc "contextless" (p: ^GtkCssProvider) {
	gtk_style_context_add_provider_for_screen(gdk_screen_get_default(), p, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION)
}
gx_css_provider_remove :: proc "contextless" (p: ^GtkCssProvider) {
	gtk_style_context_remove_provider_for_screen(gdk_screen_get_default(), p)
}
gx_icon_search_path_add :: proc "contextless" (dir: cstring) {
	gtk_icon_theme_append_search_path(gtk_icon_theme_get_default(), dir)
}

// ---- window and widgets ----

gx_window_get_focus :: proc "contextless" (w: ^GtkWidget) -> ^GtkWidget { return gtk_window_get_focus(w) }
gx_window_set_focus :: proc "contextless" (w, focus: ^GtkWidget) { gtk_window_set_focus(w, focus) }

// GTK 3 titles a header bar only when it is the titlebar itself; here it sits in a holder
// (app_gtk3_linux.odin), and in the content while the window is fullscreen.
gx_set_title :: proc "contextless" (title: cstring) {
	gtk_window_set_title(g_linux.window, title)
	gtk_header_bar_set_title(g_linux.header, title)
}

gx_widget_width :: proc "contextless" (w: ^GtkWidget) -> i32 { return gtk_widget_get_allocated_width(w) }
gx_widget_height :: proc "contextless" (w: ^GtkWidget) -> i32 { return gtk_widget_get_allocated_height(w) }

// Margins included, as in GTK 4.
gx_measure :: proc "contextless" (w: ^GtkWidget, o: GtkOrientation, for_size: i32) -> (minimum, natural: i32) {
	switch {
	case o == .Horizontal && for_size < 0: gtk_widget_get_preferred_width(w, &minimum, &natural)
	case o == .Horizontal:                 gtk_widget_get_preferred_width_for_height(w, for_size, &minimum, &natural)
	case for_size < 0:                     gtk_widget_get_preferred_height(w, &minimum, &natural)
	case:                                  gtk_widget_get_preferred_height_for_width(w, for_size, &minimum, &natural)
	}
	return
}

// The gesture is the widget's object data, released with it. A capture one sees a press on any
// descendant before its target does; the press goes on.
gx_on_press :: proc "contextless" (w: ^GtkWidget, handler: rawptr, data: gpointer, capture := false) {
	press := gtk_gesture_multi_press_new(w)
	if capture do gtk_event_controller_set_propagation_phase(press, .Capture)
	g_signal_connect(press, "pressed", handler, data)
	g_object_set_data_full(w, capture ? "nv-press-capture" : "nv-press", press, rawptr(g_object_unref))
}

// A drag gesture on `w`, which owns it ("drag-begin", "drag-update", "drag-end", "cancel").
gx_drag_gesture :: proc "contextless" (w: ^GtkWidget) -> ^GtkEventController {
	drag := gtk_gesture_drag_new(w)
	g_object_set_data_full(w, "nv-drag", drag, rawptr(g_object_unref))
	return drag
}

// The widget a capture press went to: its GdkWindow's (an entry has its own).
gx_press_target :: proc "contextless" (gesture: ^GtkEventController, _, _: f64) -> ^GtkWidget {
	ev := gtk_gesture_get_last_event(gesture, gtk_gesture_single_get_current_sequence(gesture))
	return ev != nil ? gtk_get_event_widget(ev) : nil
}

// GTK 3 has no can-target: the widget is marked, and an overlay that gets it as a child lets the
// pointer through it (gx_core_overlay_add).
@(private = "file") NV_NO_TARGET :: "nv-no-target"

gx_widget_set_can_target :: proc "contextless" (w: ^GtkWidget, can: bool) {
	g_object_set_data(w, NV_NO_TARGET, can ? nil : w)
}

gx_label_set_wrap :: proc "contextless" (l: ^GtkWidget) {
	gtk_label_set_line_wrap(l, true)
	gtk_label_set_line_wrap_mode(l, PANGO_WRAP_WORD_CHAR)
}

gx_entry_get_text :: proc "contextless" (e: ^GtkWidget) -> cstring { return gtk_entry_get_text(e) }
gx_entry_set_text :: proc "contextless" (e: ^GtkWidget, text: cstring) { gtk_entry_set_text(e, text) }

// GTK 3 filters by glob, case-sensitively: "json" becomes "*.[jJ][sS][oO][nN]", as GTK 4's suffix
// matches in any case.
gx_file_filter_add_extension :: proc(filter: rawptr, ext: string) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "*.")
	for r in ext {
		lower, upper := r, r
		if r >= 'A' && r <= 'Z' do lower = r + 32
		if r >= 'a' && r <= 'z' do upper = r - 32
		if lower == upper {
			strings.write_rune(&b, r)
		} else {
			strings.write_byte(&b, '[')
			strings.write_rune(&b, lower)
			strings.write_rune(&b, upper)
			strings.write_byte(&b, ']')
		}
	}
	gtk_file_filter_add_pattern(filter, strings.to_cstring(&b))
}

// GTK 4's save dialog always asks before replacing a file; GTK 3's only when told to.
gx_file_chooser_confirm_overwrite :: proc "contextless" (chooser: rawptr) {
	gtk_file_chooser_set_do_overwrite_confirmation(chooser, true)
}

gx_open_uri :: proc "contextless" (uri: cstring) -> bool {
	err: ^GError
	ok := gtk_show_uri_on_window(g_linux.window, uri, 0, &err)
	if err != nil do g_error_free(err)
	return bool(ok)
}

gx_clipboard_set_text :: proc "contextless" (text: cstring) -> bool {
	cb := gtk_clipboard_get(GDK_SELECTION_CLIPBOARD)
	if cb == nil do return false
	gtk_clipboard_set_text(cb, text, -1)
	return true
}

// ---- stock controls and the multi-line input ----

gx_check_button_new :: proc "contextless" (label: cstring) -> ^GtkWidget { return shown(gtk_check_button_new_with_label(label)) }
gx_check_button_get_active :: proc "contextless" (b: ^GtkWidget) -> bool { return bool(gtk_toggle_button_get_active(b)) }
gx_check_button_set_active :: proc "contextless" (b: ^GtkWidget, on: bool) { gtk_toggle_button_set_active(b, gboolean(on)) }

// A radio in a group with a hidden partner we hold: GTK draws a radio only in a group, and a lone
// active radio refuses to turn off. Off is the partner's activation.
gx_radio_new :: proc "contextless" (label: cstring) -> (radio, partner: ^GtkWidget) {
	partner = gtk_radio_button_new(nil)
	g_object_ref_sink(partner)
	return shown(gtk_radio_button_new_with_label_from_widget(partner, label)), partner
}

// A popover pointing into `anchor` (its relative_to); we hold a reference until gx_popover_detach
// and an unref. Not shown: gtk_popover_popup shows it.
gx_popover_new :: proc "contextless" (anchor: ^GtkWidget) -> ^GtkWidget {
	p := gtk_popover_new(anchor)
	g_object_ref_sink(p)
	return p
}
gx_popover_set_child :: proc "contextless" (p, child: ^GtkWidget) { gtk_container_add(p, child) }
gx_popover_detach :: proc "contextless" (p: ^GtkWidget) { gtk_widget_destroy(p) }

gx_scrolled_window_new :: proc "contextless" () -> ^GtkWidget { return shown(gtk_scrolled_window_new(nil, nil)) }
gx_scrolled_window_set_child :: proc "contextless" (sw, child: ^GtkWidget) { gtk_container_add(sw, child) }
gx_scrolled_window_set_frame :: proc "contextless" (sw: ^GtkWidget) { gtk_scrolled_window_set_shadow_type(sw, 1) } // GTK_SHADOW_IN

// A child that can't scroll itself, in a GtkLayout: a GtkViewport keeps a pixel cache, an offscreen
// copy of what it shows (a whole window's worth at a 2x scale: ~45 MB fullscreen).
gx_scrolled_window_set_plain_child :: proc "contextless" (sw, child: ^GtkWidget) {
	l := shown(gtk_layout_new(nil, nil))
	gtk_widget_add_events(l, GDK_TOUCH_MASK) // touch drags for the kinetic scrolling
	gtk_layout_put(l, child, 0, 0)
	gtk_container_add(sw, l)
}

// The scrolled content's size: the layout's scroll range follows it, not the child's request.
gx_scrolled_content_size :: proc "contextless" (child: ^GtkWidget, w, h: i32) {
	gtk_widget_set_size_request(child, w, h)
	gtk_layout_set_size(gtk_widget_get_parent(child), guint(w), guint(h))
}

// A child over the text at (x, y) of the text window (the placeholder).
gx_text_view_add_child :: proc "contextless" (tv, child: ^GtkWidget, x, y: i32) {
	gtk_text_view_add_child_in_window(tv, child, 2, x, y) // GTK_TEXT_WINDOW_TEXT
}

// Wayland reports the pointer's and a touchpad's deltas differently from X11 (canvas_gtk3_linux.odin).
gx_is_wayland :: proc "contextless" () -> bool {
	d := gdk_display_get_default()
	return d != nil && g_type_name_from_instance(d) == "GdkWaylandDisplay"
}

// ---- runtime subclasses ----

// Registers `name` under `parent` with the parent's sizes; class_init writes the vfuncs.
@(private = "file")
gtk3_subclass :: proc "contextless" (parent: GType, name: cstring, class_init: proc "c" (class: rawptr, data: rawptr)) -> GType {
	q: GTypeQuery
	g_type_query(parent, &q)
	return g_type_register_static_simple(parent, name, q.class_size, rawptr(class_init), q.instance_size, nil, 0)
}

// NvHolder: a GtkFixed (no window of its own) that asks for no size and allocates each child at
// the core's frame (node_linux.odin); it draws its CSS background and border, then its children
// clipped to the rounded inside of the border (a Container's handle, object data "nv-container",
// gives the radius and the border width): GTK 3 has no overflow property.
@(private = "file") g_nv_holder_type: GType

nv_holder_type :: proc "contextless" () -> GType {
	if g_nv_holder_type == 0 {
		g_nv_holder_type = gtk3_subclass(gtk_fixed_get_type(), "NvHolder", proc "c" (class: rawptr, _: rawptr) {
			c := (^Gtk3_Widget_Class)(class)
			c.get_request_mode = proc "c" (_: ^GtkWidget) -> i32 { return GTK_SIZE_REQUEST_CONSTANT_SIZE }
			c.get_preferred_width = proc "c" (_: ^GtkWidget, minimum, natural: ^i32) { minimum^, natural^ = 0, 0 }
			c.get_preferred_height = proc "c" (_: ^GtkWidget, minimum, natural: ^i32) { minimum^, natural^ = 0, 0 }
			c.get_preferred_width_for_height = proc "c" (_: ^GtkWidget, _: i32, minimum, natural: ^i32) { minimum^, natural^ = 0, 0 }
			c.get_preferred_height_for_width = proc "c" (_: ^GtkWidget, _: i32, minimum, natural: ^i32) { minimum^, natural^ = 0, 0 }
			c.size_allocate = nv_holder_allocate
			c.draw = nv_holder_draw
		})
	}
	return g_nv_holder_type
}

// Child allocations are in the parent window's coordinates: offset by the holder's own.
@(private = "file")
nv_holder_allocate :: proc "c" (w: ^GtkWidget, a: ^GdkRectangle) {
	gtk_widget_set_allocation(w, a)
	context = g_linux.ctx
	holder_allocated(w, a.width, a.height)
	gtk_container_foreach(w, proc "c" (child: ^GtkWidget, data: rawptr) {
		if !gtk_widget_get_visible(child) do return
		context = g_linux.ctx
		a := (^GdkRectangle)(data)
		x, y, cw, ch := holder_child_rect(child)
		ca := GdkRectangle{a.x + x, a.y + y, cw, ch}
		child_size_at_least_min(child, &ca)
		gtk_widget_size_allocate(child, &ca)
	}, a)
	clip := a^
	gtk_widget_set_clip(w, &clip)
}

// GTK 3 wants a child allocated at least its minimum (its height's for that width: a wrapping
// label's plain minimum height is one word per line).
@(private = "file")
child_size_at_least_min :: proc "contextless" (child: ^GtkWidget, a: ^GdkRectangle) {
	min_w, min_h, nat: i32
	gtk_widget_get_preferred_width(child, &min_w, &nat)
	a.width = max(a.width, min_w)
	gtk_widget_get_preferred_height_for_width(child, a.width, &min_h, &nat)
	a.height = max(a.height, min_h)
}

@(private = "file")
Holder_Draw :: struct {
	box: ^GtkWidget,
	cr:  ^cairo_t,
}

@(private = "file")
nv_holder_draw :: proc "c" (w: ^GtkWidget, cr: ^cairo_t) -> gboolean {
	ctx := gtk_widget_get_style_context(w)
	ww, hh := f64(gtk_widget_get_allocated_width(w)), f64(gtk_widget_get_allocated_height(w))
	gtk_render_background(ctx, cr, 0, 0, ww, hh)
	gtk_render_frame(ctx, cr, 0, 0, ww, hh)
	radius, border: f64
	if h := (^Container_State)(g_object_get_data(w, "nv-container")); h != nil {
		radius, border = f64(int(h.container.radius + 0.5)), f64(int(h.container.border_width + 0.5))
	}
	cairo_save(cr)
	if r := max(radius - border, 0); r > 0 {
		x, y, x1, y1 := border, border, ww - border, hh - border
		r = min(r, (x1 - x) / 2, (y1 - y) / 2)
		cairo_new_sub_path(cr)
		cairo_arc(cr, x1 - r, y + r, r, -PI_2, 0)
		cairo_arc(cr, x1 - r, y1 - r, r, 0, PI_2)
		cairo_arc(cr, x + r, y1 - r, r, PI_2, 2 * PI_2)
		cairo_arc(cr, x + r, y + r, r, 2 * PI_2, 3 * PI_2)
		cairo_close_path(cr)
		cairo_clip(cr)
	}
	d := Holder_Draw{w, cr}
	gtk_container_foreach(w, proc "c" (child: ^GtkWidget, data: rawptr) {
		d := (^Holder_Draw)(data)
		gtk_container_propagate_draw(d.box, child, d.cr)
	}, &d)
	cairo_restore(cr)
	return false
}

@(private = "file") PI_2 :: 1.5707963267948966

// The core's overlay on GTK 3: a GtkOverlay (each overlay child in a window of its own, so the
// topmost takes the pointer) whose main child is the base and whose overlay children sit at the
// core's frames.
@(private = "file")
on_overlay_position :: proc "c" (_, child: ^GtkWidget, alloc: ^GdkRectangle, _: gpointer) -> gboolean {
	context = g_linux.ctx
	x, y, w, h := holder_child_rect(child)
	alloc^ = {x, y, w, h}
	child_size_at_least_min(child, alloc)
	return true
}

} // when NV_GTK == 3
