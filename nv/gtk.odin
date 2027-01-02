#+build linux:default
#+private
package nv

// Minimal hand-written GTK / GObject / GIO bindings used by the Linux backend. Names match the C
// API so the GTK docs apply directly. The backend builds against GTK 4 (the default) or GTK 3.24
// (`-define:NV_GTK=3`, nvbuild's --gtk=3). Odin's build tags can't see a define, so what differs
// lives under `when NV_GTK == 3`: the bindings and the gx_* procs of gtk3_linux.odin /
// gtk4_linux.odin, which the shared files call for anything the two versions spell differently, and
// the *_gtk3_linux.odin / *_gtk4_linux.odin files whose whole body is one version's. This file
// declares what both versions have with the same C signature.

NV_GTK :: #config(NV_GTK, 4)
#assert(NV_GTK == 3 || NV_GTK == 4, "NV_GTK is 3 or 4")

// GTK 3's GDK is a library of its own; GTK 4's is inside libgtk-4.
when NV_GTK == 3 {
	foreign import gtk "system:gtk-3"
	foreign import gdk "system:gdk-3"
} else {
	foreign import gtk "system:gtk-4"
	foreign import gdk "system:gtk-4"
}
foreign import gobj "system:gobject-2.0"
foreign import gio  "system:gio-2.0"
foreign import cairo "system:cairo"
foreign import glib "system:glib-2.0"
foreign import pango "system:pango-1.0"
foreign import pangocairo "system:pangocairo-1.0"
foreign import pangoft2 "system:pangoft2-1.0"
foreign import fontconfig "system:fontconfig"

GType    :: distinct uint
gboolean :: b32
guint    :: u32
gulong   :: uint
gpointer :: rawptr
GSourceFunc :: proc "c" (data: gpointer) -> gboolean

// Opaque instance types; only ever used behind a pointer.
GObject          :: struct {}
GtkWidget        :: struct {}
GtkApplication   :: struct {}
GtkListItem      :: struct {}
GtkSingleSelection :: struct {}
GtkListItemFactory :: struct {}
GtkEventController :: struct {}
GtkCssProvider     :: struct {}
GdkDisplay         :: struct {}
cairo_t            :: struct {}
cairo_surface_t    :: struct {}
cairo_pattern_t    :: struct {}
cairo_scaled_font_t :: struct {}
GBytes             :: struct {}
GError             :: struct {}
GdkTexture         :: struct {}
PangoAttrList      :: struct {}
PangoAttribute     :: struct {}
PangoFontMap       :: struct {}
FcConfig           :: struct {}

PANGO_SCALE :: 1024
PANGO_STYLE_ITALIC :: i32(2)
CAIRO_FONT_SLANT_ITALIC :: i32(1)
CAIRO_FONT_WEIGHT_BOLD  :: i32(1)
CAIRO_FILTER_NEAREST    :: i32(3)
CAIRO_EXTEND_PAD        :: i32(3)

GdkRectangle :: struct {
	x, y, width, height: i32,
}

cairo_font_extents_t :: struct {
	ascent, descent, height, max_x_advance, max_y_advance: f64,
}

cairo_text_extents_t :: struct {
	x_bearing, y_bearing, width, height, x_advance, y_advance: f64,
}

cairo_glyph_t :: struct {
	index: uint, // unsigned long
	x, y:  f64,
}

GTK_EVENT_CONTROLLER_SCROLL_BOTH_AXES :: u32(3) // VERTICAL | HORIZONTAL
GDK_SCROLL_UNIT_WHEEL                 :: i32(0) // notches; GDK_SCROLL_UNIT_SURFACE (1) is pixels

CAIRO_LINE_CAP_BUTT  :: i32(0)
CAIRO_LINE_CAP_ROUND :: i32(1)
CAIRO_LINE_JOIN_MITER :: i32(0)
CAIRO_LINE_JOIN_ROUND :: i32(1)
CAIRO_FORMAT_ARGB32  :: i32(0)

// GtkInputPurpose / GtkInputHints, for on-screen keyboards
GTK_INPUT_PURPOSE_DIGITS   :: i32(2)
GTK_INPUT_PURPOSE_NUMBER   :: i32(3)
GTK_INPUT_PURPOSE_PASSWORD :: i32(8)
GTK_INPUT_PURPOSE_PIN      :: i32(9)
GTK_INPUT_HINT_UPPERCASE_SENTENCES :: u32(1 << 6)

GTypeQuery :: struct {
	type:          GType,
	type_name:     cstring,
	class_size:    guint,
	instance_size: guint,
}

GInterfaceInfo :: struct {
	interface_init:     proc "c" (iface: gpointer, data: gpointer),
	interface_finalize: proc "c" (iface: gpointer, data: gpointer),
	interface_data:     gpointer,
}

GListModelInterface :: struct {
	g_iface:       [2]GType, // GTypeInterface: g_type, g_instance_type
	get_item_type: proc "c" (list: gpointer) -> GType,
	get_n_items:   proc "c" (list: gpointer) -> guint,
	get_item:      proc "c" (list: gpointer, position: guint) -> gpointer,
}

GtkOrientation :: enum i32 { Horizontal = 0, Vertical = 1 }
GtkCustomMeasureFunc  :: proc "c" (widget: ^GtkWidget, orientation: GtkOrientation, for_size: i32, minimum, natural, minimum_baseline, natural_baseline: ^i32)
GtkCustomAllocateFunc :: proc "c" (widget: ^GtkWidget, width, height, baseline: i32)
GtkStackTransitionType :: enum i32 {
	None = 0, Crossfade = 1, Slide_Right = 2, Slide_Left = 3, Slide_Up = 4, Slide_Down = 5,
	Slide_Left_Right = 6, Slide_Up_Down = 7,
}
GtkAlign       :: enum i32 { Fill = 0, Start = 1, End = 2, Center = 3 }
GtkPropagationPhase :: enum i32 { None = 0, Capture = 1, Bubble = 2, Target = 3 }
GtkOverflow    :: enum i32 { Visible = 0, Hidden = 1 }
PangoEllipsizeMode :: enum i32 { None = 0, Start = 1, Middle = 2, End = 3 }
GtkJustification   :: enum i32 { Left = 0, Right = 1, Center = 2, Fill = 3 }
PANGO_WRAP_WORD_CHAR :: i32(2)

G_APPLICATION_DEFAULT_FLAGS :: i32(0)
G_APPLICATION_NON_UNIQUE    :: i32(1 << 5)
G_SOURCE_REMOVE             :: gboolean(false)
G_SOURCE_CONTINUE           :: gboolean(true)
G_PRIORITY_HIGH_IDLE        :: 100 // ahead of GTK's resize (+10) and paint (+20)
// GDK_PRIORITY_REDRAW (G_PRIORITY_HIGH_IDLE + 20): the frame clock's paint.
GDK_PRIORITY_REDRAW         :: 120
GTK_INVALID_LIST_POSITION   :: guint(0xffffffff)
GTK_STYLE_PROVIDER_PRIORITY_APPLICATION :: guint(600)

@(default_calling_convention="c")
foreign gobj {
	g_object_get_type            :: proc() -> GType ---
	g_object_new                 :: proc(type: GType, first_property_name: cstring, #c_vararg args: ..any) -> ^GObject ---
	g_object_unref               :: proc(object: gpointer) ---
	g_type_name_from_instance    :: proc(instance: gpointer) -> cstring ---
	g_type_query                 :: proc(type: GType, query: ^GTypeQuery) ---
	g_type_check_instance_is_a   :: proc(instance: gpointer, iface_type: GType) -> gboolean ---
	g_type_register_static_simple :: proc(parent: GType, name: cstring, class_size: guint, class_init: rawptr, instance_size: guint, instance_init: rawptr, flags: i32) -> GType ---
	g_type_add_interface_static  :: proc(instance_type, interface_type: GType, info: ^GInterfaceInfo) ---
	g_signal_connect_data        :: proc(instance: gpointer, detailed_signal: cstring, c_handler: rawptr, data: gpointer, destroy_data: rawptr, connect_flags: i32) -> gulong ---
	g_object_ref_sink            :: proc(object: gpointer) -> gpointer ---
	g_object_ref                 :: proc(object: gpointer) -> gpointer ---
	g_object_set                 :: proc(object: gpointer, first_property_name: cstring, #c_vararg args: ..any) ---
	g_object_set_data            :: proc(object: gpointer, key: cstring, data: gpointer) ---
	g_object_get_data            :: proc(object: gpointer, key: cstring) -> gpointer ---
	g_signal_handlers_disconnect_matched :: proc(instance: gpointer, mask: i32, signal_id: guint, detail: u32, closure, func, data: gpointer) -> guint ---
}

G_SIGNAL_MATCH_DATA :: i32(1 << 4)
G_CONNECT_AFTER     :: i32(1 << 0)

// Registers `name` under `parent` with the parent's sizes; class_init writes the vfuncs.
gx_subclass :: proc "contextless" (parent: GType, name: cstring, class_init: proc "c" (class: rawptr, data: rawptr)) -> GType {
	q: GTypeQuery
	g_type_query(parent, &q)
	return g_type_register_static_simple(parent, name, q.class_size, rawptr(class_init), q.instance_size, nil, 0)
}

@(default_calling_convention="c")
foreign glib {
	g_idle_add :: proc(function: GSourceFunc, data: gpointer) -> guint ---
	g_idle_add_full :: proc(priority: i32, function: GSourceFunc, data: gpointer, notify: rawptr) -> guint ---
	g_timeout_add :: proc(interval: guint, function: GSourceFunc, data: gpointer) -> guint ---
	g_bytes_new    :: proc(data: rawptr, size: uint) -> ^GBytes ---
	g_bytes_unref  :: proc(bytes: ^GBytes) ---
	g_error_free   :: proc(error: ^GError) ---
	g_free         :: proc(mem: rawptr) ---
	g_set_prgname  :: proc(prgname: cstring) ---
}

@(default_calling_convention="c")
foreign gio {
	g_list_model_get_type      :: proc() -> GType ---
	g_list_model_items_changed :: proc(list: gpointer, position, removed, added: guint) ---
	g_application_run          :: proc(application: gpointer, argc: i32, argv: [^]cstring) -> i32 ---
	g_application_quit         :: proc(application: gpointer) ---
	g_application_id_is_valid  :: proc(application_id: cstring) -> gboolean ---
	g_settings_schema_source_get_default :: proc() -> gpointer ---
	g_settings_schema_source_lookup      :: proc(source: gpointer, schema_id: cstring, recursive: gboolean) -> gpointer ---
	g_settings_schema_has_key            :: proc(schema: gpointer, name: cstring) -> gboolean ---
	g_settings_schema_unref              :: proc(schema: gpointer) ---
	g_settings_new                       :: proc(schema_id: cstring) -> gpointer ---
	g_settings_get_enum                  :: proc(settings: gpointer, key: cstring) -> i32 ---
	g_file_get_path :: proc(file: rawptr) -> cstring --- // g_free it
}

// The same C signature in GTK 3 and 4.
@(default_calling_convention="c")
foreign gtk {
	gtk_application_new        :: proc(application_id: cstring, flags: i32) -> ^GtkApplication ---
	gtk_application_window_new :: proc(application: ^GtkApplication) -> ^GtkWidget ---
	gtk_window_set_title        :: proc(window: ^GtkWidget, title: cstring) ---
	gtk_window_set_default_size :: proc(window: ^GtkWidget, width, height: i32) ---
	gtk_window_get_default_size :: proc(window: ^GtkWidget, width, height: ^i32) ---
	gtk_window_set_titlebar     :: proc(window: ^GtkWidget, titlebar: ^GtkWidget) ---
	gtk_window_fullscreen       :: proc(window: ^GtkWidget) ---
	gtk_window_maximize         :: proc(window: ^GtkWidget) ---
	gtk_window_set_decorated    :: proc(window: ^GtkWidget, setting: gboolean) ---
	gtk_window_present          :: proc(window: ^GtkWidget) ---

	gtk_header_bar_new        :: proc() -> ^GtkWidget ---
	gtk_header_bar_pack_start :: proc(bar: ^GtkWidget, child: ^GtkWidget) ---
	gtk_header_bar_pack_end   :: proc(bar: ^GtkWidget, child: ^GtkWidget) ---

	gtk_stack_new                    :: proc() -> ^GtkWidget ---
	gtk_stack_set_visible_child      :: proc(stack: ^GtkWidget, child: ^GtkWidget) ---
	gtk_stack_set_transition_type    :: proc(stack: ^GtkWidget, transition: GtkStackTransitionType) ---
	gtk_stack_get_transition_running :: proc(stack: ^GtkWidget) -> gboolean ---

	gtk_widget_set_margin_start  :: proc(widget: ^GtkWidget, margin: i32) ---
	gtk_widget_set_margin_end    :: proc(widget: ^GtkWidget, margin: i32) ---
	gtk_widget_set_margin_top    :: proc(widget: ^GtkWidget, margin: i32) ---
	gtk_widget_set_margin_bottom :: proc(widget: ^GtkWidget, margin: i32) ---
	gtk_widget_set_size_request  :: proc(widget: ^GtkWidget, width, height: i32) ---
	gtk_widget_get_parent        :: proc(widget: ^GtkWidget) -> ^GtkWidget ---
	gtk_widget_queue_allocate    :: proc(widget: ^GtkWidget) --- // 3.20
	gtk_widget_get_size_request  :: proc(widget: ^GtkWidget, width, height: ^i32) ---
	gtk_widget_set_vexpand       :: proc(widget: ^GtkWidget, expand: gboolean) ---
	gtk_widget_set_hexpand       :: proc(widget: ^GtkWidget, expand: gboolean) ---
	gtk_widget_set_valign        :: proc(widget: ^GtkWidget, align: GtkAlign) ---
	gtk_widget_set_halign        :: proc(widget: ^GtkWidget, align: GtkAlign) ---
	gtk_widget_set_visible       :: proc(widget: ^GtkWidget, visible: gboolean) ---
	gtk_widget_set_sensitive     :: proc(widget: ^GtkWidget, sensitive: gboolean) ---
	gtk_widget_set_focus_on_click :: proc(widget: ^GtkWidget, focus_on_click: gboolean) ---
	gtk_widget_grab_focus        :: proc(widget: ^GtkWidget) --- // a gboolean in GTK 4, void in 3: never read
	gtk_widget_get_mapped        :: proc(widget: ^GtkWidget) -> gboolean ---
	gtk_widget_is_ancestor       :: proc(widget, ancestor: ^GtkWidget) -> gboolean ---
	gtk_widget_get_ancestor      :: proc(widget: ^GtkWidget, widget_type: GType) -> ^GtkWidget ---
	gtk_entry_get_type           :: proc() -> GType ---
	gtk_event_controller_set_propagation_phase :: proc(controller: ^GtkEventController, phase: GtkPropagationPhase) ---
	gtk_event_controller_get_widget            :: proc(controller: ^GtkEventController) -> ^GtkWidget ---
	gtk_gesture_single_set_touch_only          :: proc(gesture: ^GtkEventController, touch_only: gboolean) ---
	gtk_gesture_single_get_current_sequence    :: proc(gesture: ^GtkEventController) -> rawptr --- // nil: the pointer's
	gtk_gesture_set_state                      :: proc(gesture: ^GtkEventController, state: i32) -> gboolean --- // GtkEventSequenceState
	gtk_widget_set_tooltip_text  :: proc(widget: ^GtkWidget, text: cstring) ---
	gtk_widget_set_has_tooltip   :: proc(widget: ^GtkWidget, has: gboolean) ---
	gtk_tooltip_set_text         :: proc(tooltip: rawptr, text: cstring) ---
	gtk_tooltip_set_tip_area     :: proc(tooltip: rawptr, rect: ^GdkRectangle) ---
	gtk_widget_queue_draw        :: proc(widget: ^GtkWidget) ---
	gtk_widget_add_tick_callback :: proc(widget: ^GtkWidget, callback: rawptr, user: gpointer, notify: rawptr) -> guint ---
	gtk_widget_remove_tick_callback :: proc(widget: ^GtkWidget, id: guint) ---

	gtk_overlay_new         :: proc() -> ^GtkWidget ---
	gtk_overlay_add_overlay :: proc(overlay: ^GtkWidget, widget: ^GtkWidget) ---

	gtk_css_provider_new     :: proc() -> ^GtkCssProvider ---
	gtk_settings_get_default :: proc() -> gpointer ---

	gtk_box_new             :: proc(orientation: GtkOrientation, spacing: i32) -> ^GtkWidget ---
	gtk_box_set_homogeneous :: proc(box: ^GtkWidget, homogeneous: gboolean) ---

	gtk_file_chooser_native_new       :: proc(title: cstring, parent: ^GtkWidget, action: i32, accept_label, cancel_label: cstring) -> rawptr --- // GTK 3.20
	gtk_native_dialog_set_modal       :: proc(dialog: rawptr, modal: gboolean) ---
	gtk_native_dialog_show            :: proc(dialog: rawptr) ---
	gtk_file_chooser_get_file         :: proc(chooser: rawptr) -> rawptr --- // GFile*, owned
	gtk_file_chooser_set_current_name :: proc(chooser: rawptr, name: cstring) ---
	gtk_file_chooser_add_filter       :: proc(chooser: rawptr, filter: rawptr) ---
	gtk_file_filter_new               :: proc() -> rawptr ---
	gtk_file_filter_set_name          :: proc(filter: rawptr, name: cstring) ---

	gtk_label_new           :: proc(str: cstring) -> ^GtkWidget ---
	gtk_label_set_text      :: proc(label: ^GtkWidget, str: cstring) ---
	gtk_label_set_xalign    :: proc(label: ^GtkWidget, xalign: f32) ---
	gtk_label_set_ellipsize :: proc(label: ^GtkWidget, mode: PangoEllipsizeMode) ---
	gtk_label_set_lines     :: proc(label: ^GtkWidget, lines: i32) --- // 3.10
	gtk_label_set_justify   :: proc(label: ^GtkWidget, jtype: GtkJustification) ---
	gtk_label_set_attributes :: proc(label: ^GtkWidget, attrs: ^PangoAttrList) ---
	gtk_entry_set_attributes :: proc(entry: ^GtkWidget, attrs: ^PangoAttrList) ---

	gtk_button_new            :: proc() -> ^GtkWidget ---
	gtk_button_new_with_label :: proc(label: cstring) -> ^GtkWidget ---
	gtk_button_set_label      :: proc(button: ^GtkWidget, label: cstring) ---

	gtk_entry_new                  :: proc() -> ^GtkWidget ---
	gtk_entry_set_placeholder_text :: proc(entry: ^GtkWidget, text: cstring) ---
	gtk_entry_set_has_frame        :: proc(entry: ^GtkWidget, setting: gboolean) ---
	gtk_editable_select_region     :: proc(editable: ^GtkWidget, start_pos, end_pos: i32) ---
	gtk_editable_set_position      :: proc(editable: ^GtkWidget, position: i32) ---
	gtk_entry_grab_focus_without_selecting :: proc(entry: ^GtkWidget) --- // a gboolean in GTK 4: never read
	gtk_entry_set_visibility       :: proc(entry: ^GtkWidget, visible: gboolean) ---
	gtk_entry_set_input_purpose    :: proc(entry: ^GtkWidget, purpose: i32) ---
	gtk_entry_set_input_hints      :: proc(entry: ^GtkWidget, hints: u32) ---

	gtk_drawing_area_new :: proc() -> ^GtkWidget ---
	gtk_gesture_drag_get_start_point    :: proc(gesture: ^GtkEventController, x, y: ^f64) -> gboolean ---
	gtk_gesture_get_bounding_box_center :: proc(gesture: ^GtkEventController, x, y: ^f64) -> gboolean ---
	gtk_gesture_group                   :: proc(group_gesture, gesture: ^GtkEventController) ---

	gtk_toggle_button_new        :: proc() -> ^GtkWidget ---
	gtk_toggle_button_new_with_label :: proc(label: cstring) -> ^GtkWidget ---
	gtk_toggle_button_set_active :: proc(button: ^GtkWidget, is_active: gboolean) ---
	gtk_toggle_button_get_active :: proc(button: ^GtkWidget) -> gboolean ---
	gtk_image_set_pixel_size     :: proc(image: ^GtkWidget, pixel_size: i32) ---

	// Stock controls (controls_linux.odin)
	gtk_switch_new                   :: proc() -> ^GtkWidget ---
	gtk_switch_get_active            :: proc(sw: ^GtkWidget) -> gboolean ---
	gtk_switch_set_active            :: proc(sw: ^GtkWidget, is_active: gboolean) ---
	gtk_check_button_new_with_label  :: proc(label: cstring) -> ^GtkWidget ---
	gtk_scale_new_with_range         :: proc(orientation: GtkOrientation, min, max, step: f64) -> ^GtkWidget ---
	gtk_scale_set_draw_value         :: proc(scale: ^GtkWidget, draw_value: gboolean) ---
	gtk_scale_set_digits             :: proc(scale: ^GtkWidget, digits: i32) ---
	gtk_range_set_value              :: proc(range: ^GtkWidget, value: f64) ---
	gtk_range_get_value              :: proc(range: ^GtkWidget) -> f64 ---
	gtk_range_set_increments         :: proc(range: ^GtkWidget, step, page: f64) ---
	gtk_range_set_round_digits       :: proc(range: ^GtkWidget, round_digits: i32) ---
	gtk_popover_set_pointing_to      :: proc(popover: ^GtkWidget, rect: ^GdkRectangle) ---
	gtk_popover_set_position         :: proc(popover: ^GtkWidget, position: i32) ---
	gtk_popover_popup                :: proc(popover: ^GtkWidget) --- // 3.22
	gtk_popover_popdown              :: proc(popover: ^GtkWidget) --- // 3.22
	gtk_widget_create_pango_layout   :: proc(widget: ^GtkWidget, text: cstring) -> rawptr --- // PangoLayout*, owned
	gtk_widget_get_pango_context     :: proc(widget: ^GtkWidget) -> rawptr --- // PangoContext*, the widget's

	// Multi-line input (input_linux.odin)
	gtk_text_view_new                :: proc() -> ^GtkWidget ---
	gtk_text_view_get_buffer         :: proc(text_view: ^GtkWidget) -> rawptr --- // GtkTextBuffer*, the view's
	gtk_text_view_set_wrap_mode      :: proc(text_view: ^GtkWidget, wrap_mode: i32) ---
	gtk_text_view_set_accepts_tab    :: proc(text_view: ^GtkWidget, accepts_tab: gboolean) ---
	gtk_text_view_set_left_margin    :: proc(text_view: ^GtkWidget, margin: i32) ---
	gtk_text_view_set_right_margin   :: proc(text_view: ^GtkWidget, margin: i32) ---
	gtk_text_view_set_top_margin     :: proc(text_view: ^GtkWidget, margin: i32) --- // 3.18
	gtk_text_view_set_bottom_margin  :: proc(text_view: ^GtkWidget, margin: i32) --- // 3.18
	gtk_text_view_set_input_hints    :: proc(text_view: ^GtkWidget, hints: u32) ---
	gtk_text_buffer_set_text         :: proc(buffer: rawptr, text: cstring, len: i32) ---
	gtk_text_buffer_get_bounds       :: proc(buffer: rawptr, start, end: ^GtkTextIter) ---
	gtk_text_buffer_get_text         :: proc(buffer: rawptr, start, end: ^GtkTextIter, include_hidden_chars: gboolean) -> cstring --- // g_free it
	gtk_text_buffer_get_char_count   :: proc(buffer: rawptr) -> i32 ---
	gtk_text_buffer_select_range     :: proc(buffer: rawptr, ins, bound: ^GtkTextIter) ---
	gtk_text_buffer_place_cursor     :: proc(buffer: rawptr, where_: ^GtkTextIter) ---
	gtk_scrolled_window_set_min_content_height :: proc(scrolled_window: ^GtkWidget, height: i32) ---
	gtk_scrolled_window_get_vadjustment :: proc(scrolled_window: ^GtkWidget) -> rawptr ---
	gtk_adjustment_get_value     :: proc(adjustment: rawptr) -> f64 ---
	gtk_adjustment_set_value     :: proc(adjustment: rawptr, value: f64) ---
	gtk_adjustment_get_upper     :: proc(adjustment: rawptr) -> f64 ---
	gtk_adjustment_get_page_size :: proc(adjustment: rawptr) -> f64 ---
}

// GtkTextIter: an opaque struct on the stack (gtktextiter.h: 14 fields, 80 bytes on 64-bit).
GtkTextIter :: struct #align(8) { _: [80]u8 }

GTK_WRAP_WORD_CHAR   :: i32(3)
GTK_POS_BOTTOM       :: i32(3)

@(default_calling_convention="c")
foreign gdk {
	gdk_frame_clock_get_frame_time :: proc(clock: rawptr) -> i64 --- // µs
	gdk_display_get_default :: proc() -> ^GdkDisplay ---
	gdk_display_sync        :: proc(display: ^GdkDisplay) ---
}

@(default_calling_convention="c")
foreign cairo {
	cairo_save             :: proc(cr: ^cairo_t) ---
	cairo_restore          :: proc(cr: ^cairo_t) ---
	cairo_translate        :: proc(cr: ^cairo_t, tx, ty: f64) ---
	cairo_rotate           :: proc(cr: ^cairo_t, angle: f64) ---
	cairo_scale            :: proc(cr: ^cairo_t, sx, sy: f64) ---
	cairo_set_source_rgba  :: proc(cr: ^cairo_t, r, g, b, a: f64) ---
	cairo_set_line_width   :: proc(cr: ^cairo_t, width: f64) ---
	cairo_set_line_cap     :: proc(cr: ^cairo_t, cap: i32) ---
	cairo_set_line_join    :: proc(cr: ^cairo_t, join: i32) ---
	cairo_clip             :: proc(cr: ^cairo_t) ---
	cairo_push_group       :: proc(cr: ^cairo_t) ---
	cairo_pop_group_to_source :: proc(cr: ^cairo_t) ---
	cairo_paint_with_alpha :: proc(cr: ^cairo_t, alpha: f64) ---
	cairo_new_path         :: proc(cr: ^cairo_t) ---
	cairo_move_to          :: proc(cr: ^cairo_t, x, y: f64) ---
	cairo_line_to          :: proc(cr: ^cairo_t, x, y: f64) ---
	cairo_close_path       :: proc(cr: ^cairo_t) ---
	cairo_rectangle        :: proc(cr: ^cairo_t, x, y, w, h: f64) ---
	cairo_arc              :: proc(cr: ^cairo_t, xc, yc, radius, angle1, angle2: f64) ---
	cairo_fill             :: proc(cr: ^cairo_t) ---
	cairo_stroke           :: proc(cr: ^cairo_t) ---
	cairo_select_font_face :: proc(cr: ^cairo_t, family: cstring, slant, weight: i32) ---
	cairo_set_font_size    :: proc(cr: ^cairo_t, size: f64) ---
	cairo_font_extents     :: proc(cr: ^cairo_t, extents: ^cairo_font_extents_t) ---
	cairo_text_extents     :: proc(cr: ^cairo_t, utf8: cstring, extents: ^cairo_text_extents_t) ---
	cairo_show_text        :: proc(cr: ^cairo_t, utf8: cstring) ---
	cairo_show_glyphs      :: proc(cr: ^cairo_t, glyphs: [^]cairo_glyph_t, num_glyphs: i32) ---
	cairo_glyph_free       :: proc(glyphs: [^]cairo_glyph_t) ---
	cairo_get_scaled_font  :: proc(cr: ^cairo_t) -> ^cairo_scaled_font_t ---
	// Into *glyphs when it is not nil and *num_glyphs entries hold them, else a new array (cairo_glyph_free).
	cairo_scaled_font_text_to_glyphs :: proc(font: ^cairo_scaled_font_t, x, y: f64, utf8: [^]u8, utf8_len: i32, glyphs: ^[^]cairo_glyph_t, num_glyphs: ^i32, clusters, num_clusters, cluster_flags: rawptr) -> i32 ---
	cairo_set_source_surface     :: proc(cr: ^cairo_t, surface: ^cairo_surface_t, x, y: f64) ---
	cairo_get_source             :: proc(cr: ^cairo_t) -> ^cairo_pattern_t ---
	cairo_pattern_set_filter     :: proc(pattern: ^cairo_pattern_t, filter: i32) ---
	cairo_pattern_set_extend     :: proc(pattern: ^cairo_pattern_t, extend: i32) ---
	cairo_image_surface_create   :: proc(format: i32, width, height: i32) -> ^cairo_surface_t ---
	cairo_image_surface_get_data :: proc(surface: ^cairo_surface_t) -> [^]u8 ---
	cairo_image_surface_get_stride :: proc(surface: ^cairo_surface_t) -> i32 ---
	cairo_surface_mark_dirty     :: proc(surface: ^cairo_surface_t) ---
	cairo_surface_flush          :: proc(surface: ^cairo_surface_t) ---
	cairo_surface_destroy        :: proc(surface: ^cairo_surface_t) ---
	cairo_surface_set_device_scale :: proc(surface: ^cairo_surface_t, x_scale, y_scale: f64) ---
	cairo_create                 :: proc(target: ^cairo_surface_t) -> ^cairo_t ---
	cairo_destroy                :: proc(cr: ^cairo_t) ---
}

// Pango text attributes (font_linux.odin) and the fontconfig registration of loaded fonts.
@(default_calling_convention="c")
foreign pango {
	pango_attr_list_new          :: proc() -> ^PangoAttrList ---
	pango_attr_list_insert       :: proc(list: ^PangoAttrList, attr: ^PangoAttribute) --- // takes the attribute
	pango_attr_list_unref        :: proc(list: ^PangoAttrList) ---
	pango_attr_family_new        :: proc(family: cstring) -> ^PangoAttribute ---
	pango_attr_size_new_absolute :: proc(size: i32) -> ^PangoAttribute --- // device units × PANGO_SCALE
	pango_attr_weight_new        :: proc(weight: i32) -> ^PangoAttribute ---
	pango_attr_style_new         :: proc(style: i32) -> ^PangoAttribute ---
	pango_attr_foreground_new       :: proc(red, green, blue: u16) -> ^PangoAttribute ---
	pango_attr_foreground_alpha_new :: proc(alpha: u16) -> ^PangoAttribute --- // 1.38
	pango_layout_get_pixel_size  :: proc(layout: rawptr, width, height: ^i32) ---
	pango_attr_letter_spacing_new :: proc(spacing: i32) -> ^PangoAttribute --- // × PANGO_SCALE
	pango_context_get_font_description :: proc(ctx: rawptr) -> rawptr --- // PangoFontDescription*, the context's
	pango_font_description_get_size :: proc(desc: rawptr) -> i32 ---
	pango_font_description_get_size_is_absolute :: proc(desc: rawptr) -> gboolean ---
}

@(default_calling_convention="c")
foreign pangocairo {
	pango_cairo_font_map_get_default :: proc() -> ^PangoFontMap ---
	pango_cairo_context_get_resolution :: proc(ctx: rawptr) -> f64 --- // dpi, < 0 unset
}

@(default_calling_convention="c")
foreign pangoft2 {
	pango_fc_font_map_config_changed :: proc(fcfontmap: ^PangoFontMap) ---
}

@(default_calling_convention="c")
foreign fontconfig {
	FcConfigGetCurrent     :: proc() -> ^FcConfig ---
	FcConfigAppFontAddFile :: proc(config: ^FcConfig, file: cstring) -> i32 ---
}

g_signal_connect :: proc "c" (instance: gpointer, signal: cstring, handler: rawptr, data: gpointer) -> gulong {
	return g_signal_connect_data(instance, signal, handler, data, nil, 0)
}
