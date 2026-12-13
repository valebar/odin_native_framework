#+build linux:android
#+private
package nv

// Android scaffold backend: the overlay is an nv.NvHolderView whose children the core places, the
// scrim a clickable translucent View, the FAB an ImageButton (or a Button when it has a title) on an
// accent GradientDrawable (56dp by its minimum size), the tab bar a LinearLayout of clickable icon +
// title items (the platform has no BottomNavigationView; that is Material Components), and the
// timer nv.NvTimer (Handler.postDelayed). Every child of the overlay is clickable, so a touch on it
// stops there instead of reaching the views under it (a ViewGroup offers a touch to lower siblings
// when the top child ignores it). nv.NvTapListener forwards the clicks; its `kind` says which
// handle it carries.

import "core:sys/posix"

@(private) ANDROID_SHAPE_OVAL     :: 1 // GradientDrawable.OVAL

@(private) TAP_SCRIM :: 0
@(private) TAP_FAB   :: 1
@(private) TAP_TAB   :: 2 // + the tab index
@(private) TAP_DIALOG :: -1 // a dialog's scrim; the handle is its global ref (dialog_android.odin)
@(private) TAP_CONTAINER :: -2 // a tap row (container_android.odin)

@(private)
_view_set_hidden :: proc(v: View, hidden: bool) {
	view_set_visibility(g_android.env, jobject(v), hidden ? ANDROID_VIEW_GONE : ANDROID_VIEW_VISIBLE)
}

// ViewGroup.FOCUS_BEFORE_DESCENDANTS (a ViewGroup's default) / FOCUS_BLOCK_DESCENDANTS, which also
// takes the focus from a descendant that has it. The base under the drawer is always a ViewGroup.
@(private) ANDROID_FOCUS_BEFORE_DESCENDANTS :: 0x20000
@(private) ANDROID_FOCUS_BLOCK_DESCENDANTS  :: 0x60000

@(private)
_view_set_enabled :: proc(v: View, enabled: bool) {
	view_group_set_descendant_focusability(g_android.env, jobject(v), enabled ? ANDROID_FOCUS_BEFORE_DESCENDANTS : ANDROID_FOCUS_BLOCK_DESCENDANTS)
}

// An nv.NvHolderView holding the base; the core places the children.
@(private)
_overlay_init :: proc(h: ^Overlay_Handle) {
	env := g_android.env
	root := holder_view_new(env)
	view_group_add_view_simple(env, root, jobject(h.base))
	h.root = View(root)
}

// An added child goes above the earlier ones and takes the touches under it; a label lets them
// through, as on iOS and Windows (a tap row's). The place is the core's.
@(private)
_overlay_place :: proc(h: ^Overlay_Handle, child: View, place: Overlay_Place, add: bool) {
	if !add do return
	env := g_android.env
	if !jni_is_instance_of(env, jobject(child), jni_class_ref(env, &jc_text_view)) do view_set_clickable(env, jobject(child), true)
	view_group_add_view_simple(env, jobject(h.root), jobject(child))
}

@(private)
_overlay_scrim_init :: proc(h: ^Overlay_Handle) {
	env := g_android.env
	scrim := view_new(env, g_android.activity)
	view_set_background_color(env, scrim, ANDROID_SCRIM_ARGB)
	android_on_tap(env, scrim, h, TAP_SCRIM) // clickable: the touch stops at the scrim
	view_group_add_view_simple(env, jobject(h.root), scrim)
	h.scrim = View(android_own_ref(env, scrim))
	jni_delete_local_ref(env, scrim)
}

@(private)
_fab_init :: proc(h: ^Fab_Handle) {
	env := g_android.env
	activity := g_android.activity
	accent := android_argb(theme_palette().accent)
	white := Color{1, 1, 1, 1}
	icon := android_icon_image(env, h.fab.icon, white)
	if icon == {} && h.fab.title == "" do icon = android_icon_image(env, .Add, white) // no image for it here
	defer if icon.drawable != nil do jni_delete_local_ref(env, icon.drawable)
	bg := gradient_drawable_new(env)
	gradient_drawable_set_color(env, bg, accent)
	b: jobject
	if h.fab.title == "" && icon != {} {
		b = image_button_new(env, activity)
		gradient_drawable_set_shape(env, bg, ANDROID_SHAPE_OVAL)
		android_image_view_set_icon(env, b, icon)
		image_view_set_color_filter(env, b, android_argb(white))
		pad := android_dp(16) // a 24dp icon in the 56dp circle
		view_set_padding(env, b, pad, pad, pad, pad)
		view_set_minimum_width(env, b, android_dp(56))
	} else { // extended: the title, with the icon before it
		b = button_new(env, activity)
		gradient_drawable_set_corner_radius(env, bg, f32(android_dp(28)))
		text_view_set_text(env, b, h.fab.title)
		text_view_set_text_color(env, b, android_argb(white))
		if icon.drawable != nil {
			text_view_set_compound_drawables_start(env, b, icon.drawable, nil, nil, nil)
		} else if icon.res != 0 {
			text_view_set_compound_drawables_relative_with_intrinsic_bounds(env, b, icon.res, 0, 0, 0)
		}
		if icon != {} do text_view_set_compound_drawable_padding(env, b, android_dp(8))
		view_set_padding(env, b, android_dp(20), 0, android_dp(20), 0)
	}
	view_set_minimum_height(env, b, android_dp(56))
	view_set_background(env, b, bg)
	view_set_elevation(env, b, f32(android_dp(6)))
	h.target = rawptr(android_on_tap(env, b, h, TAP_FAB))
	h.root = View(android_own_ref(env, b))
	h.control = rawptr(h.root)
	jni_delete_local_ref(env, bg)
	jni_delete_local_ref(env, b)
}

// One tab's icon and title (Tabbar_Handle.items, in the scope's arena), recolored on selection.
@(private) Android_Tab :: struct {
	image: jobject, // nil without an icon
	title: jobject,
}

@(private)
_tabbar_init :: proc(h: ^Tabbar_Handle) {
	env := g_android.env
	activity := g_android.activity
	bar := linear_layout_new(env, activity)
	linear_layout_set_orientation(env, bar, int(Axis.Horizontal))
	view_set_background_color(env, bar, android_argb(theme_palette().surface))
	view_set_elevation(env, bar, f32(android_dp(8)))
	tabs := make([]Android_Tab, len(h.tabs), scope_allocator(scope_current()))
	for t, i in h.tabs {
		item := linear_layout_new(env, activity)
		linear_layout_set_orientation(env, item, int(Axis.Vertical))
		linear_layout_set_gravity(env, item, ANDROID_GRAVITY_CENTER)
		pad := android_dp(6)
		view_set_padding(env, item, 0, pad, 0, pad)
		if icon := android_icon_image(env, t.icon, theme_palette().secondary_text); icon != {} {
			img := image_view_new(env, activity)
			android_image_view_set_icon(env, img, icon)
			if icon.drawable != nil do jni_delete_local_ref(env, icon.drawable)
			lp := linear_lp_new(env, android_dp(24), android_dp(24), 0)
			view_group_add_view(env, item, img, lp)
			jni_delete_local_ref(env, lp)
			tabs[i].image = android_own_ref(env, img)
			jni_delete_local_ref(env, img)
		}
		title := text_view_new(env, activity)
		text_view_set_text(env, title, t.title)
		text_view_set_text_size(env, title, 12)
		text_view_set_single_line(env, title) // measured at the titles' width, a wrapped one would make the bar taller
		lp := linear_lp_new(env, LAYOUT_WRAP_CONTENT, LAYOUT_WRAP_CONTENT, 0)
		view_group_add_view(env, item, title, lp)
		jni_delete_local_ref(env, lp)
		tabs[i].title = android_own_ref(env, title)
		jni_delete_local_ref(env, title)

		android_on_tap(env, item, h, TAP_TAB + i)
		item_lp := linear_lp_new(env, 0, LAYOUT_WRAP_CONTENT, 1)
		view_group_add_view(env, bar, item, item_lp)
		jni_delete_local_ref(env, item_lp)
		jni_delete_local_ref(env, item)
	}
	h.items = raw_data(tabs)
	h.root = View(android_own_ref(env, bar))
	h.control = rawptr(h.root)
	jni_delete_local_ref(env, bar)
	tabbar_paint(h, h.selected)
}

@(private)
_tabbar_select :: proc(h: ^Tabbar_Handle) {
	tabbar_paint(h, h.selected)
}

// The selected tab in the accent, the others in the secondary text color.
@(private)
tabbar_paint :: proc(h: ^Tabbar_Handle, selected: int) {
	env := g_android.env
	p := theme_palette()
	tabs := ([^]Android_Tab)(h.items)[:len(h.tabs)]
	for t, i in tabs {
		c := android_argb(i == selected ? p.accent : p.secondary_text)
		if t.image != nil do image_view_set_color_filter(env, t.image, c)
		text_view_set_text_color(env, t.title, c)
	}
}

// post_main: any thread writes the ^Timer into a pipe that the UI thread's ALooper watches, so
// no JNI (a worker has no JNIEnv). A write of at most PIPE_BUF bytes is atomic, so posts from
// several threads keep their order. A full pipe (8192 pending posts) blocks the poster.
foreign import libandroid "system:android"

@(private) ALOOPER_POLL_CALLBACK :: -2
@(private) ALOOPER_EVENT_INPUT   :: 1

@(private)
ALooper_Callback :: #type proc "c" (fd: i32, events: i32, data: rawptr) -> i32

@(default_calling_convention = "c", private)
foreign libandroid {
	ALooper_forThread :: proc() -> rawptr ---
	ALooper_addFd     :: proc(looper: rawptr, fd: i32, ident: i32, events: i32, callback: ALooper_Callback, data: rawptr) -> i32 ---
}

@(private) g_post_fd: posix.FD = -1 // the pipe's write end

// From _run, on the UI thread.
@(private)
post_start :: proc() {
	fds: [2]posix.FD
	if posix.pipe(&fds) != .OK do panic("nv: no pipe for post_main")
	if ALooper_addFd(ALooper_forThread(), i32(fds[0]), ALOOPER_POLL_CALLBACK, ALOOPER_EVENT_INPUT, post_on_input, nil) != 1 {
		panic("nv: cannot watch the post_main pipe")
	}
	g_post_fd = fds[1]
}

@(private)
_post_timer :: proc(t: ^Timer) {
	t := t
	for {
		n := posix.write(g_post_fd, ([^]u8)(&t), size_of(t))
		if n == size_of(t) do return
		if n < 0 && posix.errno() == .EINTR do continue
		panic("nv: post_main write failed")
	}
}

@(private)
post_on_input :: proc "c" (fd: i32, events: i32, data: rawptr) -> i32 {
	buf: [64]^Timer
	n := posix.read(posix.FD(fd), ([^]u8)(&buf[0]), size_of(buf)) // whole pointers: the writes are atomic
	if n <= 0 do return 0 // stop watching; never happens while the write end is open
	for t in buf[:n / size_of(^Timer)] do timer_fire(t)
	return 1
}

@(private)
_post_delayed :: proc(ms: int, t: ^Timer) {
	nv_timer_start(g_android.env, i64(uintptr(t)), i64(max(ms, 0)))
}

@(export, link_name="Java_nv_NvTimer_nativeOnTimer")
jni_on_timer :: proc "c" (env: JNI_Env, _: jclass, timer: jlong) {
	g_android.env = env
	timer_fire((^Timer)(uintptr(timer)))
}

// Makes `v` clickable through an nv.NvTapListener carrying `handle` and `kind`; returns the
// listener's global ref, which the scope deletes.
@(private)
android_on_tap :: proc(env: JNI_Env, v: jobject, handle: rawptr, kind: int) -> jobject {
	listener := nv_tap_listener_new(env, i64(uintptr(handle)), kind)
	view_set_on_click_listener(env, v, listener) // makes it clickable too
	ref := android_own_ref(env, listener)
	jni_delete_local_ref(env, listener)
	return ref
}

@(export, link_name="Java_nv_NvTapListener_nativeOnTap")
jni_on_tap :: proc "c" (env: JNI_Env, _: jclass, handle: jlong, kind: jint) {
	g_android.env = env
	switch {
	case kind == TAP_DIALOG:
		dialog_scrim_notify(rawptr(uintptr(handle)))
	case kind == TAP_CONTAINER:
		h := (^Container_State)(uintptr(handle))
		context = h.ctx
		container_tap_notify(h)
	case kind == TAP_SCRIM:
		h := (^Overlay_Handle)(uintptr(handle))
		context = h.ctx
		overlay_scrim_notify(h)
	case kind == TAP_FAB:
		h := (^Fab_Handle)(uintptr(handle))
		context = h.ctx
		fab_notify(h)
	case:
		h := (^Tabbar_Handle)(uintptr(handle))
		context = h.ctx
		i := int(kind) - TAP_TAB
		if i < 0 || i >= len(h.tabs) do return
		tabbar_paint(h, i) // before the notify: its on_tab may pop the page, which frees h
		tabbar_notify(h, i)
	}
}

// The android.R.drawable resource id of an icon, 0 when there is none.
@(private)
android_icon_res :: proc(env: JNI_Env, icon: Icon) -> int {
	name := android_icon_names[icon]
	if name == "" do return 0
	return int(jni_get_static_int_field(env, "android/R$drawable", name))
}
