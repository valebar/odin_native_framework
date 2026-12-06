#+private
package nv

// The backend contract: every operation the shared core (nv.odin) asks of a platform, one field
// each, with the backends' exact signatures. Each backend implements them as the `_`-prefixed
// procs of its files (picked by build tags) and g_backend binds them, so a backend that lacks one,
// or has it with another signature, fails to compile for its target (nvbuild check). The core
// calls g_backend.x(..); a backend calls its own _x directly; the tests install a mock
// (mock_test.odin). What each operation must do is documented where the core uses it: g_nav (run
// may return before the root page is shown, as on Android), Dialog, Image / Fetch, and the theme's
// backend comment above g_theme.
//
// The draw procs (_fill_rect, _stroke_rect, _draw_line, _fill_ellipse, _stroke_ellipse,
// _stroke_arc, _stroke_polyline, _fill_polygon, _clip_push, _clip_pop, _transform_push, _transform_pop,
// _draw_text, _draw_text_rotated, _measure_text, _draw_image)
// belong to the contract too, but the core calls them directly: they are the canvas's hot path and
// only run inside on_draw with a Painter the backend made, so no test replaces them (the tests log
// the newer ones through g_draw_mock). A missing one fails at its call in nv.odin. _clip_push /
// _clip_pop and _transform_push / _transform_pop nest together (save the drawing state, clip or
// turn, restore it); the core keeps them balanced and in order.
@(private) Backend :: struct {
	// The app and its pages (see g_nav)
	run:                 proc(),
	nav_push:            proc(e: ^Page_Handle),
	nav_pop:             proc(top, below: ^Page_Handle) -> bool,
	nav_release:         proc(e: ^Page_Handle),
	nav_title_changed:   proc(e: ^Page_Handle),
	nav_actions_changed: proc(e: ^Page_Handle),
	nav_leading_changed: proc(e: ^Page_Handle),
	nav_trailing_changed: proc(e: ^Page_Handle),
	nav_bar_hidden_changed: proc(e: ^Page_Handle), // page_set_bar_hidden; any shown page, as the others
	nav_menu_changed:    proc(e: ^Page_Handle), // nav_shows_menu changed (scaffold_set_drawer_hidden)

	// Widgets: *_init makes h.root (and whatever else the handle holds) in the current scope
	list_init:           proc(h: ^List_Handle),
	list_reload:         proc(h: ^List_Handle),
	flex_create:         proc(f: Flex) -> View,
	container_init:      proc(h: ^Container_Handle),
	container_set_color: proc(h: ^Container_Handle),
	container_set_size:  proc(h: ^Container_Handle),
	layout_init:         proc(h: ^Layout_Handle),
	label_init:          proc(h: ^Label_Handle),
	label_set_text:      proc(h: ^Label_Handle, text: string),
	input_init:          proc(h: ^Input_Handle),
	input_text:          proc(h: ^Input_Handle, allocator := context.allocator) -> string,
	input_set_text:      proc(h: ^Input_Handle, text: string),
	input_focus:         proc(h: ^Input_Handle, select_all: bool), // keyboard focus (+ the soft keyboard), all text selected
	button_init:         proc(h: ^Button_Handle),
	button_set_title:    proc(h: ^Button_Handle, title: string),
	canvas_init:         proc(h: ^Canvas_Handle),
	canvas_redraw:       proc(h: ^Canvas_Handle),
	canvas_focus:        proc(h: ^Canvas_Handle), // keyboard focus to a canvas with on_key
	canvas_tooltip:      proc(h: ^Canvas_Handle, text: string, rect: [4]f64), // hover: the native tooltip for rect (canvas points) shows text after the platform's delay; "" takes it away (see tooltip.odin)
	canvas_cursor:       proc(h: ^Canvas_Handle, c: Cursor, over: bool), // the mouse cursor over h is now c (over); over false: the mouse left, the platform's own again (see cursor.odin)
	tip_bubble_show:     proc(h: ^Canvas_Handle, text: string, rect: [4]f64), // the long press's bubble for h's area (tip_bubble_box), over everything; replaces a shown one
	tip_bubble_hide:     proc(),
	view_set_tooltip:    proc(v: View, text: string), // a native view's own tooltip (view_set_auto)
	render_offscreen:    proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool, // see render_offscreen
	image_init:          proc(h: ^Image_Handle),
	image_set_bitmap:    proc(h: ^Image_Handle),

	// Bitmaps, fonts, assets and downloads
	bitmap_decode:       proc(b: ^Bitmap, data: []u8) -> bool,
	bitmap_free:         proc(b: ^Bitmap),
	bitmap_rgba:         proc(b: ^Bitmap, pixels: []u8) -> bool, // b.native from width * height * 4 RGBA bytes (straight alpha), copied
	bitmap_set_rgba:     proc(b: ^Bitmap, pixels: []u8) -> bool, // replace an rgba bitmap's pixels (same size)
	font_load:           proc(f: ^Font, data: []u8) -> bool,
	font_free:           proc(f: ^Font),
	asset_read:          proc(path: string, allocator := context.allocator) -> []u8,
	fetch_start:         proc(f: ^Fetch), // sets f.status and f.data, then fetch_notify on the UI thread
	open_url:            proc(url: string) -> bool,
	open_settings:       proc(actions: []string) -> bool, // none: the app's own page (see open_app_settings)
	clipboard_set:       proc(text: string) -> bool,
	quit:                proc(),
	immersive_changed:   proc(), // g_immersive changed (any time, before run too: the backend applies it once it can)
	file_open:           proc(r: ^File_Request), // see File_Request
	file_save:           proc(r: ^File_Request),
	folder_open:         proc(r: ^File_Request), // File_Request.folder: report the full path in `name`

	// Dialogs (see Dialog)
	dialog_show:         proc(h: ^Dialog_Handle),
	dialog_close:        proc(h: ^Dialog_Handle),
	dialog_set_hidden:   proc(h: ^Dialog_Handle, hidden: bool),

	// The scaffold's pieces (see Scaffold): any view's visibility (a hidden child of a Row / Column
	// takes no space), the overlay, the FAB, the tab bar and a one-shot timer
	view_set_hidden:     proc(v: View, hidden: bool),
	view_set_enabled:    proc(v: View, enabled: bool), // keyboard / focus off a subtree (under the drawer)
	overlay_init:        proc(h: ^Overlay_Handle),
	overlay_add:         proc(h: ^Overlay_Handle, child: View, place: Overlay_Place),
	overlay_place:       proc(h: ^Overlay_Handle, child: View, place: Overlay_Place),
	overlay_scrim_init:  proc(h: ^Overlay_Handle),
	fab_init:            proc(h: ^Fab_Handle),
	tabbar_init:         proc(h: ^Tabbar_Handle),
	tabbar_select:       proc(h: ^Tabbar_Handle),
	post_delayed:        proc(ms: int, t: ^Timer),
	post_timer:          proc(t: ^Timer), // from any thread: timer_fire on the main thread, soon (see post_main)

	// The theme (see g_theme)
	theme_system_dark:   proc() -> bool,
	theme_system_accent: proc() -> Color,
	theme_apply_mode:    proc(),
	theme_recolor:       proc(),
}

@(private) g_backend := Backend{
	run                 = _run,
	nav_push            = _nav_push,
	nav_pop             = _nav_pop,
	nav_release         = _nav_release,
	nav_title_changed   = _nav_title_changed,
	nav_actions_changed = _nav_actions_changed,
	nav_leading_changed = _nav_leading_changed,
	nav_trailing_changed = _nav_trailing_changed,
	nav_bar_hidden_changed = _nav_bar_hidden_changed,
	nav_menu_changed    = _nav_menu_changed,
	list_init           = _list_init,
	list_reload         = _list_reload,
	flex_create         = _flex_create,
	container_init      = _container_init,
	container_set_color = _container_set_color,
	container_set_size  = _container_set_size,
	layout_init         = _layout_init,
	label_init          = _label_init,
	label_set_text      = _label_set_text,
	input_init          = _input_init,
	input_text          = _input_text,
	input_set_text      = _input_set_text,
	input_focus         = _input_focus,
	button_init         = _button_init,
	button_set_title    = _button_set_title,
	canvas_init         = _canvas_init,
	canvas_redraw       = _canvas_redraw,
	canvas_focus        = _canvas_focus,
	canvas_tooltip      = _canvas_tooltip,
	canvas_cursor       = _canvas_cursor,
	tip_bubble_show     = _tip_bubble_show,
	tip_bubble_hide     = _tip_bubble_hide,
	view_set_tooltip    = _view_set_tooltip,
	render_offscreen    = _render_offscreen,
	image_init          = _image_init,
	image_set_bitmap    = _image_set_bitmap,
	bitmap_decode       = _bitmap_decode,
	bitmap_free         = _bitmap_free,
	bitmap_rgba         = _bitmap_rgba,
	bitmap_set_rgba     = _bitmap_set_rgba,
	font_load           = _font_load,
	font_free           = _font_free,
	asset_read          = _asset_read,
	fetch_start         = _fetch_start,
	open_url            = _open_url,
	open_settings       = _open_settings,
	clipboard_set       = _clipboard_set,
	quit                = _quit,
	immersive_changed   = _immersive_changed,
	file_open           = _file_open,
	file_save           = _file_save,
	folder_open         = _folder_open,
	dialog_show         = _dialog_show,
	dialog_close        = _dialog_close,
	dialog_set_hidden   = _dialog_set_hidden,
	view_set_hidden     = _view_set_hidden,
	view_set_enabled    = _view_set_enabled,
	overlay_init        = _overlay_init,
	overlay_add         = _overlay_add,
	overlay_place       = _overlay_place,
	overlay_scrim_init  = _overlay_scrim_init,
	fab_init            = _fab_init,
	tabbar_init         = _tabbar_init,
	tabbar_select       = _tabbar_select,
	post_delayed        = _post_delayed,
	post_timer          = _post_timer,
	theme_system_dark   = _theme_system_dark,
	theme_system_accent = _theme_system_accent,
	theme_apply_mode    = _theme_apply_mode,
	theme_recolor       = _theme_recolor,
}
