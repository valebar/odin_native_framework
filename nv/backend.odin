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
// only run inside on_draw with a Painter the backend made, so no backend replaces them: with
// g_draw_mock set (the mock logs them, the widget tester drops them) none reaches the platform. A missing one fails at its call in nv.odin. _clip_push /
// _clip_pop and _transform_push / _transform_pop nest together (save the drawing state, clip or
// turn, restore it); the core keeps them balanced and in order.
@(private) Backend :: struct {
	// The app and its pages (see g_nav)
	run:                 proc(),
	nav_push:            proc(e: ^Page_State),
	nav_pop:             proc(top, below: ^Page_State) -> bool,
	nav_release:         proc(e: ^Page_State),
	nav_chrome_changed:  proc(e: ^Page_State, parts: Chrome_Parts), // see Chrome_Part

	// Widgets: *_init makes h.root (and whatever else the handle holds) in the current scope
	list_init:           proc(h: ^List_State),
	list_reload:         proc(h: ^List_State),
	flex_create:         proc(f: Flex) -> View,
	container_init:      proc(h: ^Container_State),
	container_update:    proc(h: ^Container_State, parts: Container_Parts), // re-apply those parts of h.container
	layout_init:         proc(h: ^Layout_State),
	scroll_init:         proc(h: ^Scroll_State), // h.root scrolling a holder with h.scroll.child (h.native, if the backend keeps it)
	scroll_update:       proc(h: ^Scroll_State, parts: Scroll_Parts), // re-apply those parts; Content clamps the platform's offset to it
	scroll_set_child:    proc(h: ^Scroll_State, old: View, old_scope: ^Scope), // h.scroll.child in place of old; retires old_scope once old's views are gone
	scroll_offset:       proc(h: ^Scroll_State) -> f64, // the platform's offset now
	scroll_bar_width:    proc() -> f64, // a classic vertical scroll bar's width, 0 where it overlays the content
	label_init:          proc(h: ^Label_State),
	label_update:        proc(h: ^Label_State, parts: Label_Parts), // re-apply those parts of h.label
	label_measure_wrapped: proc(h: ^Label_State, width: f64) -> f64, // a `wrap` label's height with its lines broken at `width`
	input_init:          proc(h: ^Input_State),
	input_text:          proc(h: ^Input_State, allocator := context.allocator) -> string,
	input_set_text:      proc(h: ^Input_State, text: string),
	input_focus:         proc(h: ^Input_State, select_all: bool), // keyboard focus (+ the soft keyboard), all text selected
	input_unfocus:       proc(h: ^Input_State),
	input_focused:       proc(h: ^Input_State) -> bool, // the window's focus, kept while the window is inactive
	button_init:         proc(h: ^Button_State),
	button_update:       proc(h: ^Button_State, parts: Button_Parts), // re-apply those parts of h.button
	toggle_init:         proc(h: ^Toggle_State),
	toggle_update:       proc(h: ^Toggle_State, parts: Toggle_Parts),
	select_init:         proc(h: ^Select_State),
	select_update:       proc(h: ^Select_State, parts: Select_Parts),
	slider_init:         proc(h: ^Slider_State),
	slider_update:       proc(h: ^Slider_State, parts: Slider_Parts),
	segmented_init:      proc(h: ^Segmented_State),
	segmented_update:    proc(h: ^Segmented_State, parts: Segmented_Parts),
	menu_show:           proc(h: ^Menu_State), // pops h up at h.anchor / h.rect; menu_notify once it goes (soon after, not inside this call)
	menu_close:          proc(h: ^Menu_State), // takes it down; no menu_notify follows
	canvas_init:         proc(h: ^Canvas_State),
	canvas_redraw:       proc(h: ^Canvas_State),
	canvas_focus:        proc(h: ^Canvas_State), // keyboard focus to a canvas with on_key
	canvas_tooltip:      proc(h: ^Canvas_State, text: string, rect: [4]f64), // hover: the native tooltip for rect (canvas points) shows text after the platform's delay; "" takes it away (see tooltip.odin)
	canvas_cursor:       proc(h: ^Canvas_State, c: Cursor, over: bool), // the mouse cursor over h is now c (over); over false: the mouse left, the platform's own again (see cursor.odin)
	tip_bubble:          proc(h: ^Canvas_State, text: string, rect: [4]f64), // the long press's bubble for h's area (tip_bubble_box), over everything; replaces a shown one, nil h only hides it
	view_set_tooltip:    proc(v: View, text: string), // a native view's own tooltip (view_set_auto)
	render_offscreen:    proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool, // see render_offscreen
	image_init:          proc(h: ^Image_State),
	native_init:         proc(h: ^Native_State), // h.root = the app's view, retained (see native_supported)
	// A View_List's holders (view_list.odin): a plain view in the current scope that clips to its
	// bounds and whose children the core adds and places (view_place); holder_remove takes `child`
	// out and retires its scope (as scroll_set_child: now, or once the platform let go of it).
	holder_create:       proc() -> View,
	holder_add:          proc(holder, child: View),
	holder_remove:       proc(holder, child: View, scope: ^Scope),
	image_set_bitmap:    proc(h: ^Image_State),

	// Bitmaps, fonts, assets and downloads
	bitmap_decode:       proc(b: ^Bitmap, data: []u8) -> bool,
	bitmap_free:         proc(b: ^Bitmap),
	bitmap_scale:        proc(b: ^Bitmap, w, h: int) -> bool, // a decoded bitmap replaced by its copy at w × h (b.width / height are the old size)
	bitmap_rgba:         proc(b: ^Bitmap, pixels: []u8) -> bool, // width * height * 4 RGBA bytes (straight alpha), copied: b.native when nil, else its pixels in place
	font_load:           proc(f: ^Font, data: []u8) -> bool,
	font_free:           proc(f: ^Font),
	text_size:           proc(text: string, style: Text_Style) -> (width, height: f64), // _measure_text's answer without a canvas; style merged, size > 0
	asset_read:         proc(path: string, allocator := context.allocator) -> []u8,
	fetch_start:         proc(f: ^Fetch), // sets f.status and f.data, then fetch_notify on the UI thread
	open_url:            proc(url: string) -> bool,
	open_settings:       proc(actions: []string) -> bool, // none: the app's own page (see open_app_settings)
	clipboard_set:       proc(text: string) -> bool,
	quit:                proc(),
	immersive_changed:   proc(), // g_immersive changed (any time, before run too: the backend applies it once it can)
	file_request:        proc(r: ^File_Request), // see File_Request: a folder, else a save, else an open
	file_publish:        proc(r: ^Publish_Request), // copy r.from_path to r.target; publish_notify once, after the call

	// Dialogs (see Dialog)
	dialog_show:         proc(h: ^Dialog_State),
	dialog_close:        proc(h: ^Dialog_State),
	dialog_set_hidden:   proc(h: ^Dialog_State, hidden: bool),

	// The scaffold's pieces (see Scaffold): any view's visibility (a hidden child of a Row / Column
	// takes no space), the overlay, the FAB, the tab bar and a one-shot timer
	view_set_hidden:     proc(v: View, hidden: bool),
	// The core's layout (node.odin): a view at its node's rect in its parent node's view; a leaf's
	// natural size. Until `core_layout` the backend lays out natively and the core places nothing.
	core_layout:         bool,
	bar_view_height:     f64, // the most a bar's leading / trailing view gets (iOS's 44, Android's ActionBar height, set when a page reports its size), 0 = its natural height
	view_place:          proc(v: View, r: Rect),
	view_measure:        proc(v: View) -> [2]f64,
	view_set_enabled:    proc(v: View, enabled: bool), // keyboard / focus off a subtree (under the drawer)
	overlay_init:        proc(h: ^Overlay_Handle),
	overlay_place:       proc(h: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool), // add: first put child above the earlier ones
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
	nav_chrome_changed  = _nav_chrome_changed,
	list_init           = _list_init,
	list_reload         = _list_reload,
	flex_create         = _flex_create,
	container_init      = _container_init,
	container_update    = _container_update,
	layout_init         = _layout_init,
	scroll_init         = _scroll_init,
	scroll_update       = _scroll_update,
	scroll_set_child    = _scroll_set_child,
	scroll_offset       = _scroll_offset,
	scroll_bar_width    = _scroll_bar_width,
	label_init          = _label_init,
	label_update        = _label_update,
	label_measure_wrapped = _label_measure_wrapped,
	input_init          = _input_init,
	input_text          = _input_text,
	input_set_text      = _input_set_text,
	input_focus         = _input_focus,
	input_unfocus       = _input_unfocus,
	input_focused       = _input_focused,
	button_init         = _button_init,
	button_update       = _button_update,
	toggle_init         = _toggle_init,
	toggle_update       = _toggle_update,
	select_init         = _select_init,
	select_update       = _select_update,
	slider_init         = _slider_init,
	slider_update       = _slider_update,
	segmented_init      = _segmented_init,
	segmented_update    = _segmented_update,
	menu_show           = _menu_show,
	menu_close          = _menu_close,
	canvas_init         = _canvas_init,
	canvas_redraw       = _canvas_redraw,
	canvas_focus        = _canvas_focus,
	canvas_tooltip      = _canvas_tooltip,
	canvas_cursor       = _canvas_cursor,
	tip_bubble          = _tip_bubble,
	view_set_tooltip    = _view_set_tooltip,
	render_offscreen    = _render_offscreen,
	image_init          = _image_init,
	native_init         = _native_init,
	holder_create       = _holder_create,
	holder_add          = _holder_add,
	holder_remove       = _holder_remove,
	image_set_bitmap    = _image_set_bitmap,
	bitmap_decode       = _bitmap_decode,
	bitmap_free         = _bitmap_free,
	bitmap_scale        = _bitmap_scale,
	bitmap_rgba         = _bitmap_rgba,
	font_load           = _font_load,
	font_free           = _font_free,
	text_size           = _text_size,
	asset_read          = _asset_read,
	fetch_start         = _fetch_start,
	open_url            = _open_url,
	open_settings       = _open_settings,
	clipboard_set       = _clipboard_set,
	quit                = _quit,
	immersive_changed   = _immersive_changed,
	file_request        = _file_request,
	file_publish        = _file_publish,
	dialog_show         = _dialog_show,
	dialog_close        = _dialog_close,
	dialog_set_hidden   = _dialog_set_hidden,
	view_set_hidden     = _view_set_hidden,
	core_layout         = true, // every backend places views at the core's frames (3d)
	bar_view_height     = ODIN_PLATFORM_SUBTARGET_IOS ? 44 : 0,
	view_place          = _view_place,
	view_measure        = _view_measure,
	view_set_enabled    = _view_set_enabled,
	overlay_init        = _overlay_init,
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
