#+build linux:default
#+private
package nv

// The GTK 4 bindings that GTK 3 lacks or spells differently, and GTK 4's side of the gx_* procs
// (gtk.odin): mostly the GTK 4 call itself. gtk3_linux.odin has the same names for GTK 3.

import "core:strings"

_ :: strings

when NV_GTK == 4 {

foreign import cairo4 "system:cairo"

foreign import gtk4 "system:gtk-4"

@(default_calling_convention="c")
foreign gtk4 {
	gtk_window_set_child        :: proc(window: ^GtkWidget, child: ^GtkWidget) ---
	gtk_window_is_fullscreen    :: proc(window: ^GtkWidget) -> gboolean ---

	gtk_header_bar_remove     :: proc(bar: ^GtkWidget, child: ^GtkWidget) ---
	gtk_header_bar_set_show_title_buttons :: proc(bar: ^GtkWidget, setting: gboolean) ---

	gtk_stack_add_child :: proc(stack: ^GtkWidget, child: ^GtkWidget) -> rawptr --- // GtkStackPage*, not owned
	gtk_stack_remove    :: proc(stack: ^GtkWidget, child: ^GtkWidget) ---

	gtk_widget_set_overflow      :: proc(widget: ^GtkWidget, overflow: GtkOverflow) ---
	gtk_widget_add_css_class     :: proc(widget: ^GtkWidget, css_class: cstring) ---
	gtk_widget_remove_css_class  :: proc(widget: ^GtkWidget, css_class: cstring) ---
	gtk_root_get_focus           :: proc(root: ^GtkWidget) -> ^GtkWidget ---
	gtk_root_set_focus           :: proc(root, focus: ^GtkWidget) ---
	gtk_widget_get_first_child   :: proc(widget: ^GtkWidget) -> ^GtkWidget ---
	gtk_widget_get_next_sibling  :: proc(widget: ^GtkWidget) -> ^GtkWidget ---
	gtk_widget_set_can_target    :: proc(widget: ^GtkWidget, can_target: gboolean) ---

	gtk_overlay_set_child      :: proc(overlay: ^GtkWidget, child: ^GtkWidget) ---
	gtk_overlay_remove_overlay :: proc(overlay: ^GtkWidget, widget: ^GtkWidget) ---

	gtk_css_provider_load_from_data   :: proc(provider: ^GtkCssProvider, data: cstring, length: int) --- // every 4.x (4.12+ prefers load_from_string)
	gtk_style_context_add_provider_for_display :: proc(display: ^GdkDisplay, provider: gpointer, priority: guint) ---
	gtk_style_context_remove_provider_for_display :: proc(display: ^GdkDisplay, provider: gpointer) ---
	gdk_display_get_clipboard         :: proc(display: ^GdkDisplay) -> rawptr ---
	gdk_clipboard_set_text            :: proc(clipboard: rawptr, text: cstring) ---
	gtk_icon_theme_get_for_display    :: proc(display: ^GdkDisplay) -> rawptr ---
	gtk_icon_theme_add_search_path    :: proc(theme: rawptr, path: cstring) ---
	gtk_show_uri                      :: proc(parent: ^GtkWidget, uri: cstring, timestamp: u32) --- // deprecated in 4.10, kept in GTK 4

	gtk_scrolled_window_new       :: proc() -> ^GtkWidget ---
	gtk_scrolled_window_set_child :: proc(scrolled_window: ^GtkWidget, child: ^GtkWidget) ---

	gtk_box_append  :: proc(box: ^GtkWidget, child: ^GtkWidget) ---
	gtk_box_prepend :: proc(box: ^GtkWidget, child: ^GtkWidget) ---
	gtk_box_remove  :: proc(box: ^GtkWidget, child: ^GtkWidget) ---

	gtk_file_filter_add_suffix :: proc(filter: rawptr, suffix: cstring) --- // 4.4

	gtk_custom_layout_new         :: proc(request_mode: rawptr, measure: GtkCustomMeasureFunc, allocate: GtkCustomAllocateFunc) -> rawptr --- // GtkLayoutManager*
	gtk_widget_set_layout_manager :: proc(widget: ^GtkWidget, layout_manager: rawptr) --- // takes it
	gtk_widget_get_width          :: proc(widget: ^GtkWidget) -> i32 ---
	gtk_widget_get_height         :: proc(widget: ^GtkWidget) -> i32 ---
	gtk_widget_measure            :: proc(widget: ^GtkWidget, orientation: GtkOrientation, for_size: i32, minimum, natural, minimum_baseline, natural_baseline: ^i32) ---
	gtk_widget_allocate           :: proc(widget: ^GtkWidget, width, height, baseline: i32, transform: rawptr) ---
	gtk_widget_size_allocate      :: proc(widget: ^GtkWidget, allocation: ^GdkRectangle, baseline: i32) ---
	gtk_widget_should_layout      :: proc(widget: ^GtkWidget) -> gboolean ---

	gtk_button_new_from_icon_name :: proc(icon_name: cstring) -> ^GtkWidget ---
	gtk_button_set_child          :: proc(button: ^GtkWidget, child: ^GtkWidget) ---
	gtk_image_new_from_icon_name  :: proc(icon_name: cstring) -> ^GtkWidget ---
	gtk_toggle_button_set_group   :: proc(button: ^GtkWidget, group: ^GtkWidget) ---

	gtk_label_set_wrap      :: proc(label: ^GtkWidget, wrap: gboolean) ---
	gtk_label_set_wrap_mode :: proc(label: ^GtkWidget, mode: i32) ---

	gtk_editable_get_text :: proc(editable: ^GtkWidget) -> cstring ---
	gtk_editable_set_text :: proc(editable: ^GtkWidget, text: cstring) ---

	gtk_list_view_new                :: proc(model: ^GtkSingleSelection, factory: ^GtkListItemFactory) -> ^GtkWidget ---
	gtk_list_view_get_type           :: proc() -> GType ---
	gtk_signal_list_item_factory_new :: proc() -> ^GtkListItemFactory ---
	gtk_list_item_get_position       :: proc(self: ^GtkListItem) -> guint ---
	gtk_list_item_set_child          :: proc(self: ^GtkListItem, child: ^GtkWidget) ---
	gtk_list_item_get_child          :: proc(self: ^GtkListItem) -> ^GtkWidget ---

	gtk_single_selection_new            :: proc(model: ^GObject) -> ^GtkSingleSelection ---
	gtk_single_selection_get_selected   :: proc(self: ^GtkSingleSelection) -> guint ---
	gtk_single_selection_set_autoselect :: proc(self: ^GtkSingleSelection, autoselect: gboolean) ---
	gtk_single_selection_set_selected   :: proc(self: ^GtkSingleSelection, position: guint) ---
	gtk_single_selection_set_can_unselect :: proc(self: ^GtkSingleSelection, can_unselect: gboolean) ---

	gtk_drawing_area_set_draw_func      :: proc(area: ^GtkWidget, draw_func: rawptr, user_data: gpointer, destroy: rawptr) ---
	gtk_widget_get_color                :: proc(widget: ^GtkWidget, color: ^GdkRGBA4) --- // GTK 4.10
	gtk_drawing_area_set_content_width  :: proc(area: ^GtkWidget, width: i32) ---
	gtk_drawing_area_set_content_height :: proc(area: ^GtkWidget, height: i32) ---
	gdk_texture_new_from_bytes :: proc(bytes: ^GBytes, error: ^^GError) -> ^GdkTexture ---
	gdk_texture_get_width      :: proc(texture: ^GdkTexture) -> i32 ---
	gdk_texture_get_height     :: proc(texture: ^GdkTexture) -> i32 ---
	gdk_texture_download       :: proc(texture: ^GdkTexture, data: [^]u8, stride: uint) ---
	gdk_memory_texture_new     :: proc(width, height: i32, format: i32, bytes: ^GBytes, stride: uint) -> ^GdkTexture ---
	gtk_picture_new             :: proc() -> ^GtkWidget ---
	gtk_picture_set_paintable   :: proc(picture: ^GtkWidget, paintable: rawptr) ---
	gtk_picture_set_content_fit :: proc(picture: ^GtkWidget, fit: i32) --- // GTK 4.8

	gtk_widget_add_controller            :: proc(widget: ^GtkWidget, controller: ^GtkEventController) ---
	gtk_gesture_drag_new                 :: proc() -> ^GtkEventController ---
	gtk_gesture_zoom_new                 :: proc() -> ^GtkEventController ---
	gtk_gesture_rotate_new               :: proc() -> ^GtkEventController ---
	gtk_gesture_click_new                :: proc() -> ^GtkEventController ---
	gtk_widget_pick                      :: proc(widget: ^GtkWidget, x, y: f64, flags: i32) -> ^GtkWidget ---
	gtk_event_controller_scroll_new      :: proc(flags: u32) -> ^GtkEventController ---
	gtk_event_controller_scroll_get_unit :: proc(controller: ^GtkEventController) -> i32 --- // GTK 4.8
	gtk_event_controller_motion_new      :: proc() -> ^GtkEventController ---
	gtk_event_controller_key_new         :: proc() -> ^GtkEventController ---
	gtk_event_controller_focus_new       :: proc() -> ^GtkEventController ---
	gtk_widget_set_focusable             :: proc(widget: ^GtkWidget, focusable: gboolean) ---
	gtk_widget_set_cursor_from_name      :: proc(widget: ^GtkWidget, name: cstring) --- // nil: the parent's
	gtk_event_controller_get_current_event_state :: proc(controller: ^GtkEventController) -> u32 --- // GdkModifierType

	gtk_check_button_get_active    :: proc(button: ^GtkWidget) -> gboolean ---
	gtk_check_button_set_active    :: proc(button: ^GtkWidget, setting: gboolean) ---
	gtk_check_button_new           :: proc() -> ^GtkWidget ---
	gtk_check_button_set_group     :: proc(button, group: ^GtkWidget) ---
	gtk_drop_down_new_from_strings :: proc(strings: [^]cstring) -> ^GtkWidget ---
	gtk_drop_down_set_model        :: proc(dropdown: ^GtkWidget, model: rawptr) --- // not taken
	gtk_drop_down_get_selected     :: proc(dropdown: ^GtkWidget) -> guint ---
	gtk_drop_down_set_selected     :: proc(dropdown: ^GtkWidget, position: guint) ---
	gtk_string_list_new            :: proc(strings: [^]cstring) -> rawptr ---
	gtk_popover_new                :: proc() -> ^GtkWidget ---
	gtk_popover_set_child          :: proc(popover: ^GtkWidget, child: ^GtkWidget) ---
	gtk_popover_present            :: proc(popover: ^GtkWidget) ---
	gtk_widget_set_parent          :: proc(widget: ^GtkWidget, parent: ^GtkWidget) ---
	gtk_widget_unparent            :: proc(widget: ^GtkWidget) ---
	gtk_scrolled_window_set_policy    :: proc(scrolled_window: ^GtkWidget, hscrollbar_policy, vscrollbar_policy: i32) ---
	gtk_scrolled_window_set_has_frame :: proc(scrolled_window: ^GtkWidget, has_frame: gboolean) ---
	gtk_text_view_add_overlay         :: proc(text_view: ^GtkWidget, child: ^GtkWidget, xpos, ypos: i32) ---
	gtk_event_controller_legacy_new   :: proc() -> ^GtkEventController ---
	gdk_event_get_event_type          :: proc(event: rawptr) -> i32 --- // GdkEventType
}

GDK_BUTTON_PRESS   :: i32(2)
GDK_BUTTON_RELEASE :: i32(3)
GDK_TOUCH_BEGIN    :: i32(17)
GDK_TOUCH_END      :: i32(19)
GDK_TOUCH_CANCEL   :: i32(20)

// ---- constructors (GTK 3 shows what it makes; GTK 4 widgets are visible from the start) ----

gx_show :: #force_inline proc "contextless" (w: ^GtkWidget) {}

gx_box_new :: proc "contextless" (o: GtkOrientation, spacing: i32) -> ^GtkWidget { return gtk_box_new(o, spacing) }
gx_label_new :: proc "contextless" (text: cstring) -> ^GtkWidget { return gtk_label_new(text) }
gx_button_new :: proc "contextless" () -> ^GtkWidget { return gtk_button_new() }
gx_button_new_with_label :: proc "contextless" (text: cstring) -> ^GtkWidget { return gtk_button_new_with_label(text) }
gx_button_new_from_icon_name :: proc "contextless" (name: cstring) -> ^GtkWidget {
	if d := bundled_icon_path(name); d != nil {
		b := gtk_button_new()
		gtk_widget_add_css_class(b, "image-button")
		gtk_button_set_child(b, icon_area_new(d))
		return b
	}
	return gtk_button_new_from_icon_name(name)
}
gx_image_new_from_icon_name :: proc "contextless" (name: cstring) -> ^GtkWidget {
	if d := bundled_icon_path(name); d != nil do return icon_area_new(d)
	return gtk_image_new_from_icon_name(name)
}
gx_image_set_pixel_size :: proc "contextless" (img: ^GtkWidget, size: i32) {
	if g_object_get_data(img, "nv-icon-path") != nil {
		gtk_drawing_area_set_content_width(img, size)
		gtk_drawing_area_set_content_height(img, size)
	} else {
		gtk_image_set_pixel_size(img, size)
	}
}

GdkRGBA4 :: struct { r, g, b, a: f32 }

@(default_calling_convention="c")
foreign cairo4 {
	cairo_curve_to :: proc(cr: ^cairo_t, x1, y1, x2, y2, x3, y3: f64) ---
}

// nv's bundled icons (LINUX_BUNDLED_ICONS) are drawn from their Material paths in the widget's
// colour: GTK doesn't recolour an unthemed symbolic SVG everywhere (Raspberry Pi OS's GTK 4.18
// draws its fill as it is, dark on the dark bar).
@(private = "file")
bundled_icon_path :: proc "contextless" (name: cstring) -> ^string {
	for &icon in LINUX_BUNDLED_ICONS do if string(name) == icon.name do return &icon.path
	return nil
}

@(private = "file")
icon_area_new :: proc "contextless" (d: ^string) -> ^GtkWidget {
	area := gtk_drawing_area_new()
	gtk_drawing_area_set_content_width(area, 16)
	gtk_drawing_area_set_content_height(area, 16)
	gtk_widget_set_halign(area, .Center)
	gtk_widget_set_valign(area, .Center)
	g_object_set_data(area, "nv-icon-path", d)
	gtk_drawing_area_set_draw_func(area, rawptr(on_icon_draw), d, nil)
	return area
}

@(private = "file")
on_icon_draw :: proc "c" (area: ^GtkWidget, cr: ^cairo_t, width, height: i32, user: gpointer) {
	context = g_linux.ctx
	c: GdkRGBA4
	gtk_widget_get_color(area, &c)
	w, h := f64(width), f64(height)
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
	cairo_set_source_rgba(cr, f64(c.r), f64(c.g), f64(c.b), f64(c.a))
	cairo_fill(cr)
	cairo_restore(cr)
}
gx_entry_new :: proc "contextless" () -> ^GtkWidget { return gtk_entry_new() }
gx_stack_new :: proc "contextless" () -> ^GtkWidget { return gtk_stack_new() }
gx_overlay_new :: proc "contextless" () -> ^GtkWidget { return gtk_overlay_new() }
gx_header_bar_new :: proc "contextless" () -> ^GtkWidget { return gtk_header_bar_new() }

// The core's holder (node_linux.odin): a box whose custom layout asks for no size and allocates
// each child at the core's frame.
gx_holder_new :: proc "contextless" () -> ^GtkWidget {
	box := gtk_box_new(.Vertical, 0)
	gtk_widget_set_layout_manager(box, gtk_custom_layout_new(nil, holder_measure, holder_allocate))
	return box
}

// The core's overlay over `base`: a holder, whose later children draw and take the pointer on top.
gx_core_overlay_new :: proc "contextless" (base: ^GtkWidget) -> ^GtkWidget {
	o := gx_holder_new()
	gtk_box_append(o, base)
	return o
}

gx_core_overlay_add :: proc "contextless" (overlay, child: ^GtkWidget) { gtk_box_append(overlay, child) }

@(private = "file")
holder_measure :: proc "c" (_: ^GtkWidget, _: GtkOrientation, _: i32, minimum, natural, minimum_baseline, natural_baseline: ^i32) {
	minimum^, natural^ = 0, 0
	minimum_baseline^, natural_baseline^ = -1, -1
}

// The frames count from the border box; the layout's from the content box, inside a Container's
// CSS border. A child gets at least its minimum (its height's for that width: a wrapping label).
@(private = "file")
holder_allocate :: proc "c" (w: ^GtkWidget, width, height, _: i32) {
	context = g_linux.ctx
	holder_allocated(w, width, height)
	border: i32
	if h := (^Container_State)(g_object_get_data(w, "nv-container")); h != nil do border = i32(h.container.border_width + 0.5)
	for c := gtk_widget_get_first_child(w); c != nil; c = gtk_widget_get_next_sibling(c) {
		if !gtk_widget_should_layout(c) do continue
		x, y, cw, ch := holder_child_rect(c)
		min_w, min_h, nat, mb, nb: i32
		gtk_widget_measure(c, .Horizontal, -1, &min_w, &nat, &mb, &nb)
		cw = max(cw, min_w)
		gtk_widget_measure(c, .Vertical, cw, &min_h, &nat, &mb, &nb)
		a := GdkRectangle{x - border, y - border, cw, max(ch, min_h)}
		gtk_widget_size_allocate(c, &a, -1)
	}
}

// A full-size widget that takes presses (gx_on_press) and draws its CSS background.
gx_scrim_new :: proc "contextless" () -> ^GtkWidget { return gtk_box_new(.Vertical, 0) }

// GTK 4 delivers presses to any widget: the holder is its own press target.
gx_tap_box :: proc "contextless" (holder: ^GtkWidget) -> ^GtkWidget { return holder }
gx_tap_holder :: proc "contextless" (box: ^GtkWidget) -> ^GtkWidget { return box }

// A tab bar button: one of a group (nil for the first), only one active.
gx_tab_button_new :: proc "contextless" (group: ^GtkWidget) -> ^GtkWidget {
	b := gtk_toggle_button_new()
	if group != nil do gtk_toggle_button_set_group(b, group)
	return b
}

// ---- children ----

gx_box_append :: proc "contextless" (box, child: ^GtkWidget) { gtk_box_append(box, child) }
gx_box_prepend :: proc "contextless" (box, child: ^GtkWidget) { gtk_box_prepend(box, child) }
gx_box_remove :: proc "contextless" (box, child: ^GtkWidget) { gtk_box_remove(box, child) }
gx_window_set_child :: proc "contextless" (window, child: ^GtkWidget) { gtk_window_set_child(window, child) }
gx_overlay_set_child :: proc "contextless" (overlay, child: ^GtkWidget) { gtk_overlay_set_child(overlay, child) }
gx_overlay_remove :: proc "contextless" (overlay, child: ^GtkWidget) { gtk_overlay_remove_overlay(overlay, child) }
gx_button_set_child :: proc "contextless" (button, child: ^GtkWidget) { gtk_button_set_child(button, child) }
gx_stack_add :: proc "contextless" (stack, child: ^GtkWidget) { gtk_stack_add_child(stack, child) }
gx_stack_remove :: proc "contextless" (stack, child: ^GtkWidget) { gtk_stack_remove(stack, child) }
gx_header_bar_remove :: proc "contextless" (bar, child: ^GtkWidget) { gtk_header_bar_remove(bar, child) }

// ---- style ----

gx_add_css_class :: proc "contextless" (w: ^GtkWidget, class: cstring) { gtk_widget_add_css_class(w, class) }
gx_remove_css_class :: proc "contextless" (w: ^GtkWidget, class: cstring) { gtk_widget_remove_css_class(w, class) }
gx_css_load :: proc "contextless" (p: ^GtkCssProvider, css: cstring) { gtk_css_provider_load_from_data(p, css, -1) }
gx_css_provider_add :: proc "contextless" (p: ^GtkCssProvider) {
	gtk_style_context_add_provider_for_display(gdk_display_get_default(), p, GTK_STYLE_PROVIDER_PRIORITY_APPLICATION)
}
gx_css_provider_remove :: proc "contextless" (p: ^GtkCssProvider) {
	gtk_style_context_remove_provider_for_display(gdk_display_get_default(), p)
}
gx_icon_search_path_add :: proc "contextless" (dir: cstring) {
	gtk_icon_theme_add_search_path(gtk_icon_theme_get_for_display(gdk_display_get_default()), dir)
}

// ---- window and widgets ----

gx_window_get_focus :: proc "contextless" (w: ^GtkWidget) -> ^GtkWidget { return gtk_root_get_focus(w) }
gx_window_set_focus :: proc "contextless" (w, focus: ^GtkWidget) { gtk_root_set_focus(w, focus) }
gx_set_title :: proc "contextless" (title: cstring) { gtk_window_set_title(g_linux.window, title) }
gx_widget_width :: proc "contextless" (w: ^GtkWidget) -> i32 { return gtk_widget_get_width(w) }
gx_widget_height :: proc "contextless" (w: ^GtkWidget) -> i32 { return gtk_widget_get_height(w) }

// The widget's minimum and natural size along `o` (for the other axis at `for_size`, -1: none).
gx_measure :: proc "contextless" (w: ^GtkWidget, o: GtkOrientation, for_size: i32) -> (minimum, natural: i32) {
	gtk_widget_measure(w, o, for_size, &minimum, &natural, nil, nil)
	return
}

// A press on `w` calls handler(gesture, n_press, x, y, data). A capture one sees a press on any
// descendant before its target does; the press goes on.
gx_on_press :: proc "contextless" (w: ^GtkWidget, handler: rawptr, data: gpointer, capture := false) {
	click := gtk_gesture_click_new()
	if capture do gtk_event_controller_set_propagation_phase(click, .Capture)
	g_signal_connect(click, "pressed", handler, data)
	gtk_widget_add_controller(w, click) // takes it
}

// A drag gesture on `w`, which owns it ("drag-begin", "drag-update", "drag-end", "cancel"); the
// key is GTK 3's.
gx_drag_gesture :: proc "contextless" (w: ^GtkWidget, _: cstring = "nv-drag") -> ^GtkEventController {
	drag := gtk_gesture_drag_new()
	gtk_widget_add_controller(w, drag) // takes it
	return drag
}

// The widget under a capture press at (x, y) of its gesture's widget.
gx_press_target :: proc "contextless" (gesture: ^GtkEventController, x, y: f64) -> ^GtkWidget {
	return gtk_widget_pick(gtk_event_controller_get_widget(gesture), x, y, 0)
}

// A widget the pointer passes through (a chart over a page).
gx_widget_set_can_target :: proc "contextless" (w: ^GtkWidget, can: bool) { gtk_widget_set_can_target(w, gboolean(can)) }

// Breaks lines at the allocated width, inside a word only when it alone is too wide.
gx_label_set_wrap :: proc "contextless" (l: ^GtkWidget) {
	gtk_label_set_wrap(l, true)
	gtk_label_set_wrap_mode(l, PANGO_WRAP_WORD_CHAR)
}

gx_entry_get_text :: proc "contextless" (e: ^GtkWidget) -> cstring { return gtk_editable_get_text(e) }
gx_entry_set_text :: proc "contextless" (e: ^GtkWidget, text: cstring) { gtk_editable_set_text(e, text) }

// A file filter's extension, without the dot; GTK 4 matches it in any case.
gx_file_filter_add_extension :: proc(filter: rawptr, ext: string) {
	gtk_file_filter_add_suffix(filter, strings.clone_to_cstring(ext, context.temp_allocator))
}

// GTK 4's save dialog asks before replacing a file by itself.
gx_file_chooser_confirm_overwrite :: proc "contextless" (chooser: rawptr) {}

// The desktop's handler for the URI (asynchronous, no answer).
gx_open_uri :: proc "contextless" (uri: cstring) -> bool {
	gtk_show_uri(g_linux.window, uri, 0)
	return true
}

gx_clipboard_set_text :: proc "contextless" (text: cstring) -> bool {
	display := gdk_display_get_default()
	if display == nil do return false
	gdk_clipboard_set_text(gdk_display_get_clipboard(display), text)
	return true
}

// ---- stock controls and the multi-line input ----

gx_check_button_new :: proc "contextless" (label: cstring) -> ^GtkWidget { return gtk_check_button_new_with_label(label) }
gx_check_button_get_active :: proc "contextless" (b: ^GtkWidget) -> bool { return bool(gtk_check_button_get_active(b)) }
gx_check_button_set_active :: proc "contextless" (b: ^GtkWidget, on: bool) { gtk_check_button_set_active(b, gboolean(on)) }

// A radio in a group with a hidden partner we hold: GTK draws a radio only in a group. Off is the
// partner's activation, as on GTK 3.
gx_radio_new :: proc "contextless" (label: cstring) -> (radio, partner: ^GtkWidget) {
	partner = gtk_check_button_new()
	g_object_ref_sink(partner)
	radio = gtk_check_button_new_with_label(label)
	gtk_check_button_set_group(radio, partner)
	return
}

// A popover pointing into `anchor`, its child; we hold a reference until gx_popover_detach and an unref.
gx_popover_new :: proc "contextless" (anchor: ^GtkWidget) -> ^GtkWidget {
	p := gtk_popover_new()
	g_object_ref_sink(p)
	gtk_widget_set_parent(p, anchor)
	return p
}
gx_popover_set_child :: proc "contextless" (p, child: ^GtkWidget) { gtk_popover_set_child(p, child) }
// Before the anchor goes: a finalized widget must have no children left.
gx_popover_detach :: proc "contextless" (p: ^GtkWidget) { gtk_widget_unparent(p) }

gx_scrolled_window_new :: proc "contextless" () -> ^GtkWidget { return gtk_scrolled_window_new() }
gx_scrolled_window_set_child :: proc "contextless" (sw, child: ^GtkWidget) { gtk_scrolled_window_set_child(sw, child) }
gx_scrolled_window_set_frame :: proc "contextless" (sw: ^GtkWidget) { gtk_scrolled_window_set_has_frame(sw, true) }
gx_scrolled_window_set_plain_child :: proc "contextless" (sw, child: ^GtkWidget) { gtk_scrolled_window_set_child(sw, child) } // in a GtkViewport
gx_scrolled_content_size :: proc "contextless" (child: ^GtkWidget, w, h: i32) { gtk_widget_set_size_request(child, w, h) }

// A child over the text at (x, y) of the buffer (the placeholder).
gx_text_view_add_child :: proc "contextless" (tv, child: ^GtkWidget, x, y: i32) { gtk_text_view_add_overlay(tv, child, x, y) }

} // when NV_GTK == 4
