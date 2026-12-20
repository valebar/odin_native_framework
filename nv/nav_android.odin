#+build linux:android
#+private
package nv

// Android navigation backend: the top page is the Activity's content view and its title goes to
// the ActionBar (its custom view, nv.NvTitleView), which shows an up arrow on pushed pages and the
// page's actions as its options menu (nativeOnCreateMenu adds the items, item id = index + 1;
// invalidateOptionsMenu asks for a rebuild). Popped-under pages stay alive as global refs and are
// set as content again on pop: setContentView removes the previous content first, so a page never
// has a stale parent. A page with its bar hidden hides the ActionBar (the content gets its room).

// android.R.drawable names by Icon (after icon_android.odin's drawn ones); "" shows the title as text.
@(private) android_icon_names := [Icon]cstring{
	.None     = "",
	.Add      = "ic_menu_add",
	.Edit     = "ic_menu_edit",
	.Delete   = "ic_menu_delete",
	.Search   = "ic_menu_search",
	.Share    = "ic_menu_share",
	.Settings = "ic_menu_preferences",
	.Refresh  = "ic_popup_sync",
	.Done     = "", // no public checkmark drawable
	.Info     = "ic_menu_info_details",
	.More     = "ic_menu_more",
	.Close    = "ic_menu_close_clear_cancel",
	.Menu     = "ic_menu_sort_by_size", // no public hamburger drawable; the closest set of lines
	.Home     = "ic_menu_myplaces",
	.Star     = "btn_star_big_on",
	.Person   = "", // no public person drawable
	.Hub      = "", // no public hub drawable
	.Person_Add= "", // drawn (icon_android.odin)
	.Shield    = "", // drawn (icon_android.odin)
	.Calendar  = "", // drawn (icon_android.odin)
	.Verified  = "", // drawn (icon_android.odin)
	.Download  = "", // drawn (icon_android.odin)
	.Help      = "", // drawn (icon_android.odin)
	.Copy = "", // drawn
	.Upload = "", // drawn
	.Save = "", // drawn
	.Swap = "", // drawn
	.Lock_Reset = "", // drawn
}

@(private) MENU_SHOW_AS_ACTION_IF_ROOM :: 1

@(private)
_nav_push :: proc(e: ^Page_State) {
	android_show(e)
}

@(private)
_nav_pop :: proc(top, below: ^Page_State) -> bool {
	android_show(below)
	return true
}

@(private)
_nav_release :: proc(e: ^Page_State) {
	scope_retire(e.scope) // setContentView already detached it; the scope holds the global refs
}

// The page's host (an nv.NvPageView reporting its size, made for the current Activity and owned
// by the page's scope) is the content view.
@(private)
android_show :: proc(e: ^Page_State) {
	env := g_android.env
	if e.native == nil {
		host := nv_page_view_new(env, g_android.activity, i64(uintptr(e)))
		ref := jni_new_global_ref(env, host)
		scope_on_dispose_in(e.scope, android_release_ref, rawptr(ref))
		jni_delete_local_ref(env, host)
		view_group_add_view_simple(env, ref, jobject(e.root))
		e.native = rawptr(ref)
	}
	activity_set_content_view(env, g_android.activity, jobject(e.native))
	android_chrome(e)
}

// NvPageView.onPreDraw: the host's size (px). Only the content view is attached, so `handle` is
// a page on the stack.
@(export, link_name="Java_nv_NvPageView_nativeOnSize")
jni_page_on_size :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, width, height: jint) {
	context = g_android.ctx
	g_android.env = env
	e := (^Page_State)(uintptr(handle))
	for p in g_nav {
		if p != e do continue
		callback_enter() // its exit lays out: the bar's height may change alone
		defer callback_exit()
		d := android_density()
		android_screen_read(env) // a configuration change resizes the page
		if bar := activity_get_action_bar(env, g_android.activity); bar != nil {
			if bh := f64(action_bar_get_height(env, bar)) / d; bh > 0 && bh != g_backend.bar_view_height {
				g_backend.bar_view_height = bh // the bar views' cap, as iOS's 44
				g_layout_dirty = true
			}
			jni_delete_local_ref(env, bar)
		}
		nav_layout_notify(e, f64(width) / d, f64(height) / d)
		return
	}
}

// Title, up arrow and (deferred by the framework, so an item can replace the menu from inside its
// own click) the options menu.
@(private)
android_chrome :: proc(e: ^Page_State) {
	env := g_android.env
	activity := g_android.activity
	if bar := activity_get_action_bar(env, activity); bar != nil {
		if g_android.title_view == nil do android_title_install(env, bar)
		if e.bar_hidden do action_bar_hide(env, bar)
		else do action_bar_show(env, bar)
		menu := nav_shows_menu(e) // the up arrow becomes the drawer's menu button (nativeOnMenu)
		action_bar_set_display_home_as_up_enabled(env, bar, len(g_nav) > 1 || menu)
		if menu {
			icon := android_icon_drawable(env, .Menu, theme_palette().text)
			action_bar_set_home_as_up_indicator_drawable(env, bar, icon)
			jni_delete_local_ref(env, icon)
		} else {
			action_bar_set_home_as_up_indicator(env, bar, 0) // the theme's arrow
		}
		// The bar's color is the Activity theme's (colorPrimary), as the other platforms' bars are theirs.
		jni_delete_local_ref(env, bar)
	}
	android_set_title(env, e.page.title)
	android_set_leading(env, e)
	android_set_trailing(env, e)
	activity_invalidate_options_menu(env, activity)
}

// The ActionBar shows the top page only; a lower page's changes are picked up when it is shown again.
@(private)
_nav_chrome_changed :: proc(e: ^Page_State, parts: Chrome_Parts) {
	if e != g_nav[len(g_nav) - 1] do return
	if .Menu in parts {
		android_chrome(e) // the whole bar: the up arrow becomes the menu button or the arrow again
		return
	}
	env := g_android.env
	if .Bar_Hidden in parts {
		if bar := activity_get_action_bar(env, g_android.activity); bar != nil {
			if e.bar_hidden do action_bar_hide(env, bar)
			else do action_bar_show(env, bar)
			jni_delete_local_ref(env, bar)
		}
	}
	if .Title in parts do android_set_title(env, e.page.title)
	if .Leading in parts do android_set_leading(env, e)
	if .Trailing in parts do android_set_trailing(env, e)
	if .Actions in parts do activity_invalidate_options_menu(env, g_android.activity)
}

// The page's leading view in the bar's holder; the view's reference belongs to its page's scope.
@(private)
android_set_leading :: proc(env: JNI_Env, e: ^Page_State) {
	holder := g_android.bar_leading
	if holder == nil do return
	view_group_remove_all_views(env, holder)
	if e.bar_leading == nil do return
	lp := bar_view_lp(env, e.bar_leading)
	view_group_add_view(env, holder, jobject(e.bar_leading), lp)
	jni_delete_local_ref(env, lp)
}

// The page's trailing view in the bar's right holder, as android_set_leading.
@(private)
android_set_trailing :: proc(env: JNI_Env, e: ^Page_State) {
	holder := g_android.bar_trailing
	if holder == nil do return
	view_group_remove_all_views(env, holder)
	if e.bar_trailing == nil do return
	lp := bar_view_lp(env, e.bar_trailing)
	view_group_add_view(env, holder, jobject(e.bar_trailing), lp)
	jni_delete_local_ref(env, lp)
}

// A bar view's params in its holder: the size the core gave it, else (not laid out yet) its own.
@(private)
bar_view_lp :: proc(env: JNI_Env, v: View) -> jobject {
	r := node_of(v).rect
	if r.w <= 0 && r.h <= 0 do return frame_lp_new(env, LAYOUT_WRAP_CONTENT, LAYOUT_WRAP_CONTENT)
	x0, y0, x1, y1 := android_px_rect(r)
	return frame_lp_new(env, x1 - x0, y1 - y0)
}

// The core places the top page's bar view at its natural size: its params in the bar's holder.
@(private)
nav_bar_view_place :: proc(v: View, r: Rect) -> bool {
	if len(g_nav) == 0 do return false
	e := g_nav[len(g_nav) - 1]
	if v != e.bar_leading && v != e.bar_trailing do return false
	env := g_android.env
	x0, y0, x1, y1 := android_px_rect(r)
	lp := frame_lp_new(env, x1 - x0, y1 - y0)
	view_set_layout_params(env, jobject(v), lp)
	jni_delete_local_ref(env, lp)
	return true
}

// The bar's custom view (nv.NvBarView: the leading view's holder, then nv.NvTitleView, centred as
// on iOS, then the trailing view's holder) with the title in the bar title style, once per Activity. Its context is the bar's themed one, for the bar's text color.
@(private)
android_title_install :: proc(env: JNI_Env, bar: jobject) {
	ctx := action_bar_get_themed_context(env, bar)
	bv := nv_bar_view_new(env, ctx)
	jni_delete_local_ref(env, ctx)
	tv := nv_bar_view_get_title(env, bv)
	leading := nv_bar_view_get_leading(env, bv)
	trailing := nv_bar_view_get_trailing(env, bv)
	android_style_text(env, tv, theme_bar_title()) // over the ActionBar title's own look (NvTitleView)
	lp := action_bar_layout_params_new(env, LAYOUT_MATCH_PARENT, LAYOUT_MATCH_PARENT)
	action_bar_set_custom_view(env, bar, bv, lp)
	jni_delete_local_ref(env, lp)
	action_bar_set_display_show_title_enabled(env, bar, false)
	action_bar_set_display_show_custom_enabled(env, bar, true)
	g_android.title_view = jni_new_global_ref(env, tv)
	g_android.bar_leading = jni_new_global_ref(env, leading)
	g_android.bar_trailing = jni_new_global_ref(env, trailing)
	jni_delete_local_ref(env, tv)
	jni_delete_local_ref(env, leading)
	jni_delete_local_ref(env, trailing)
	jni_delete_local_ref(env, bv)
}

// The page title: the bar's title view, and the Activity's title (accessibility, recents).
@(private)
android_set_title :: proc(env: JNI_Env, title: string) {
	activity_set_title(env, g_android.activity, title)
	if g_android.title_view != nil do text_view_set_text(env, g_android.title_view, title)
}

// `text` as a SpannableString in `s`'s typeface (none when the style sets no font: the view's
// own); a local ref.
@(private)
android_styled_text :: proc(env: JNI_Env, text: string, s: Text_Style, bold: bool) -> jobject {
	str := spannable_string_new(env, text)
	if s.font == nil do return str
	if tf := android_style_typeface(env, s, bold); tf != nil do android_set_span(env, str, typeface_span_new(env, tf), 0, android_utf16_len(text))
	return str
}

// A string's length in Java's UTF-16 units.
@(private)
android_utf16_len :: proc "contextless" (s: string) -> (n: int) {
	for r in s do n += r >= 0x10000 ? 2 : 1
	return
}

// Sets `span` (a local ref, deleted) on units start ..< end of a Spannable.
@(private)
android_set_span :: proc "contextless" (env: JNI_Env, str, span: jobject, start, end: int) {
	SPAN_EXCLUSIVE_EXCLUSIVE :: 33
	spannable_set_span(env, str, span, start, end, SPAN_EXCLUSIVE_EXCLUSIVE)
	jni_delete_local_ref(env, span)
}

// onCreateOptionsMenu: fills the (empty) menu with the top page's actions.
@(export, link_name="Java_nv_NvActivity_nativeOnCreateMenu")
jni_on_create_menu :: proc "c" (env: JNI_Env, _: jclass, menu: jobject) {
	context = g_android.ctx
	g_android.env = env
	if len(g_nav) == 0 do return
	callback_enter()
	defer callback_exit()
	e := g_nav[len(g_nav) - 1]
	for h, i in e.actions {
		title := android_styled_text(env, h.action.title, g_theme.body, false) // a text action in the body font
		item := jni_call_object(env, menu, &jm_menu_add, jv_int(0), jv_int(i + 1), jv_int(i), jv_obj(title))
		jni_delete_local_ref(env, title)
		if item == nil do continue
		if icon := android_icon_image(env, h.action.icon, theme_palette().text); icon.drawable != nil {
			jni_delete_local_ref(env, menu_item_set_icon_drawable(env, item, icon.drawable))
			jni_delete_local_ref(env, icon.drawable)
		} else if icon.res != 0 {
			jni_delete_local_ref(env, menu_item_set_icon(env, item, icon.res))
		}
		menu_item_set_show_as_action(env, item, MENU_SHOW_AS_ACTION_IF_ROOM)
		jni_delete_local_ref(env, item)
	}
}

// onOptionsItemSelected for an item other than the up arrow. False for an unknown id.
@(export, link_name="Java_nv_NvActivity_nativeOnAction")
jni_on_action :: proc "c" (env: JNI_Env, _: jclass, id: jint) -> jboolean {
	context = g_android.ctx
	g_android.env = env
	if len(g_nav) == 0 do return 0
	e := g_nav[len(g_nav) - 1]
	i := int(id) - 1
	if i < 0 || i >= len(e.actions) do return 0
	action_notify(e.actions[i])
	return 1
}

// The Activity finishes (Back on the root page, finish()): the app's quit handler.
@(export, link_name="Java_nv_NvActivity_nativeOnFinish")
jni_on_finish :: proc "c" (env: JNI_Env, _: jclass) {
	context = g_android.ctx
	g_android.env = env
	quit_notify()
}

// The Activity's lifecycle (NvActivity: an App_State's value).
@(export, link_name="Java_nv_NvActivity_nativeOnLifecycle")
jni_on_lifecycle :: proc "c" (env: JNI_Env, _: jclass, state: jint) {
	context = g_android.ctx
	g_android.env = env
	if !g_android.main_ran || state < 0 || state > jint(max(App_State)) do return
	lifecycle_notify(App_State(state))
}

// Back key or ActionBar up arrow. A modal dialog takes it first and closes, as Android dialogs
// do, then an open drawer, then the back handler. Returns false on the root page, so the default handling finishes the Activity (or moves the
// task to the back when the launcher started it).
@(export, link_name="Java_nv_NvActivity_nativeOnBack")
jni_on_back :: proc "c" (env: JNI_Env, _: jclass) -> jboolean {
	context = g_android.ctx
	g_android.env = env
	if d := dialog_top_modal(); d != nil {
		callback_enter()
		defer callback_exit()
		dialog_close(handle_of(d))
		return 1
	}
	if s := scaffold_top_drawer(); s != nil { // an open drawer closes before anything pops
		callback_enter()
		defer callback_exit()
		scaffold_close_drawer(handle_of(s))
		return 1
	}
	if back_handled() do return 1
	if len(g_nav) <= 1 do return 0
	callback_enter()
	defer callback_exit()
	pop()
	return 1
}

// The ActionBar's home button on a root page with a drawer (nav_shows_menu) toggles the drawer;
// false elsewhere, so NvActivity goes on to nativeOnBack.
@(export, link_name="Java_nv_NvActivity_nativeOnMenu")
jni_on_menu :: proc "c" (env: JNI_Env, _: jclass) -> jboolean {
	context = g_android.ctx
	g_android.env = env
	if len(g_nav) == 0 || !nav_shows_menu(g_nav[len(g_nav) - 1]) do return 0
	nav_menu_notify()
	return 1
}
