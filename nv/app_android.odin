#+build linux:android
#+private
package nv

// Android app backend. The Java embedder (nv/android/java/nv/NvActivity.java) loads libapp.so
// in its static initializer and calls nativeOnCreate on the UI thread for every Activity.
//
// The runtime's `_odin_entry_point` (the @init procs) should be the library's DT_INIT, run by
// System.loadLibrary. Odin before 085af86da spawns the linker without a shell, so
// `-Wl,-init,'_odin_entry_point'` reaches LLD with its quotes and DT_INIT is silently left out
// (desktop shared libraries lose it too). Both cases work: android_runtime_started marks the start,
// and the first jni_on_create that finds no mark runs the entry through dlsym. Since dev-2026-11 the
// Android entry point no longer calls `main` (core:sys/android/native_app_glue does, for a
// NativeActivity, on a thread of its own); here the first jni_on_create runs it on the UI thread
// (intrinsics.__entry_point, as the glue does), after it stored the env and the Activity, so main
// can load the theme's fonts. nv.run's _run only keeps the context, and the first onCreate starts
// the theme and builds the root page.
//
// The entry point runs once per process. A later Activity in the same process (a night-mode
// recreation, or a launch after Back on the root finished the Activity, which it does unless the
// launcher started the task) gets a fresh view tree from the same `build`, since views belong to
// the Activity that created them: the page stack is reset to the root first. Configuration changes such as rotation don't recreate the Activity
// (android:configChanges in the manifest).

import "base:intrinsics"
import "base:runtime"
import "core:sys/posix"

foreign import liblog "system:log"

foreign liblog {
	__android_log_write :: proc "c" (prio: i32, tag: cstring, text: cstring) -> i32 ---
}

@(private) ANDROID_LOG_INFO  :: 4
@(private) ANDROID_LOG_ERROR :: 6

@(private) g_android: struct {
	env:      JNI_Env,  // UI-thread env, refreshed on every JNI callback; nil until the first onCreate
	activity: jobject,  // global ref
	app_ctx:  jobject,  // the application Context (global ref): a headless start's, before any Activity
	loader:   jobject,  // the app's ClassLoader (global ref), for the nv shims (jni_class_ref)
	title_view: jobject, // the Activity's ActionBar title (global ref; android_title_install)
	bar_leading: jobject, // the holder of the top page's bar_leading in the ActionBar (global ref; android_title_install)
	bar_trailing: jobject, // the holder of the top page's bar_trailing (global ref; android_title_install)
	ctx:      runtime.Context, // the app's, kept by _run; every JNI callback restores it
	density:  f32,      // DisplayMetrics.density, read lazily by android_dp
	screen:   [2]int,   // DisplayMetrics' size in px, the leaves' measure limit; read again on a page size change
	cache_dir: string,  // Context.getCacheDir(), read lazily by _font_load
	started:  bool,     // the runtime started: android_runtime_started ran
	main_ran: bool,     // the app's main ran (the first onCreate)
	shown:    bool,     // an Activity built the root page, so a later onCreate is a relaunch
}

// Runs in the runtime's startup, before the app's main: at load time when the linker set DT_INIT,
// else from jni_on_create's own call of the entry point.
@(init, private)
android_runtime_started :: proc "contextless" () {
	g_android.started = true
}

// A Context for what needs no Activity (assets, the cache folder, system services): the
// Activity, else a headless start's application Context.
@(private)
android_context_obj :: proc "contextless" () -> jobject {
	return g_android.activity != nil ? g_android.activity : g_android.app_ctx
}

// Runs the runtime's entry point when loading didn't (no DT_INIT).
@(private)
android_entry :: proc "contextless" () -> bool {
	if g_android.started do return true
	__android_log_write(ANDROID_LOG_INFO, "nv", "no DT_INIT: running _odin_entry_point")
	self := posix.dlopen("libapp.so", {.NOW})
	entry := cast(proc "c" ())posix.dlsym(self, "_odin_entry_point")
	if entry == nil {
		__android_log_write(ANDROID_LOG_ERROR, "nv", "_odin_entry_point not found")
		return false
	}
	entry()
	return true
}

// NvRuntime.startHeadless: a component without an Activity (a car session, a service) starts
// the app: main runs with the application Context and nv.run keeps the root page, which the first
// Activity builds. A no-op once main ran.
@(export, link_name="Java_nv_NvRuntime_nativeStartHeadless")
jni_start_headless :: proc "c" (env: JNI_Env, _: jclass, app_ctx: jobject) {
	if g_android.main_ran || !android_entry() do return
	g_android.env = env
	g_android.app_ctx = jni_new_global_ref(env, app_ctx)
	if g_android.loader == nil {
		loader := context_get_class_loader(env, app_ctx)
		g_android.loader = jni_new_global_ref(env, loader)
		jni_delete_local_ref(env, loader)
	}
	g_android.main_ran = true
	stdout_to_logcat()
	__android_log_write(ANDROID_LOG_INFO, "nv", "headless start: running main")
	intrinsics.__entry_point()
}

// Every Activity's onCreate. The first one starts the runtime if loading didn't, then the theme,
// and builds the root page; a later one rebuilds the root page in the new Activity, so `build`
// runs once per Activity.
@(export, link_name="Java_nv_NvActivity_nativeOnCreate")
jni_on_create :: proc "c" (env: JNI_Env, _: jclass, activity: jobject) {
	// No DT_INIT: before the env and the Activity are stored, so main sees what it sees at load.
	if !android_entry() do return
	// Before main, so it can load the theme's fonts (an APK asset, a Typeface) as elsewhere.
	g_android.env = env
	if g_android.activity != nil do jni_delete_global_ref(env, g_android.activity)
	g_android.activity = jni_new_global_ref(env, activity)
	if g_android.title_view != nil { // the old Activity's
		jni_delete_global_ref(env, g_android.title_view)
		jni_delete_global_ref(env, g_android.bar_leading)
		jni_delete_global_ref(env, g_android.bar_trailing)
		g_android.title_view, g_android.bar_leading, g_android.bar_trailing = nil, nil, nil
	}
	if g_android.loader == nil {
		loader := context_get_class_loader(env, activity)
		g_android.loader = jni_new_global_ref(env, loader)
		jni_delete_local_ref(env, loader)
	}
	if !g_android.main_ran {
		g_android.main_ran = true
		stdout_to_logcat() // before main, so its prints reach logcat too
		intrinsics.__entry_point() // the app's main, which calls nv.run and returns
	}
	if len(g_nav) == 0 {
		__android_log_write(ANDROID_LOG_ERROR, "nv", "the app's main did not call nv.run")
		return
	}
	context = g_android.ctx

	callback_enter()
	defer callback_exit()
	if !g_android.shown {
		g_android.shown = true
		theme_start()
		set_content()
		return
	}
	for len(g_nav) > 1 do nav_system_pop() // pushed pages are gone with the old Activity
	dialog_close_page(g_nav[0]) // and so are the root's dialogs
	scope_retire(g_nav[0].scope) // the old root's widgets, once this callback returns
	nav_detach_scaffold(g_nav[0]) // its scaffold dies with them; the rebuild makes a new one
	g_nav[0].scope = scope_new()
	g_nav[0].root = nil // rebuilt by set_content; nil means "building" to page_set_*
	g_nav[0].native = nil // its host too, for the new Activity (the old one went with the scope)
	g_nav[0].bar_leading, g_nav[0].bar_trailing = nil, nil // old views: the rebuild sets them again
	theme_notify() // a night mode change recreates the Activity
	set_content()
}

// Unused: native_app_glue is linked for the android subtarget and references it.
@(export)
android_main :: proc "c" (app: rawptr) {}

// nv.run, from the app's main, inside the first jni_on_create, which builds the root page once
// main returned; nv.run returns and the app keeps running.
@(private)
_run :: proc() {
	g_android.ctx = context
	post_start() // no JNI: a pipe on this thread's ALooper
}

// Builds the root page's view tree and shows it in the current Activity.
@(private)
set_content :: proc() {
	nav_show_root()
	if g_immersive do _immersive_changed() // a new Activity's window shows its bars
}

// WindowInsetsController: the system bars hidden, shown again by a swipe for a moment
// (BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE 2; BEHAVIOR_DEFAULT 1), or shown.
@(private)
_immersive_changed :: proc() {
	env := g_android.env
	if env == nil || g_android.activity == nil do return // set_content applies it
	window := activity_get_window(env, g_android.activity)
	if window == nil do return
	defer jni_delete_local_ref(env, window)
	c := window_get_insets_controller(env, window)
	if c == nil do return
	defer jni_delete_local_ref(env, c)
	bars := int(window_insets_system_bars(env))
	if g_immersive {
		window_insets_controller_set_system_bars_behavior(env, c, 2)
		window_insets_controller_hide(env, c, bars)
	} else {
		window_insets_controller_set_system_bars_behavior(env, c, 1)
		window_insets_controller_show(env, c, bars)
	}
}

// Converts density-independent pixels to device pixels, rounding to the nearest pixel.
android_dp :: proc "contextless" (dp: f64) -> int {
	if g_android.density == 0 {
		env := g_android.env
		res := context_get_resources(env, android_context_obj()) // a headless start has no Activity
		metrics := resources_get_display_metrics(env, res)
		g_android.density = display_metrics_density(env, metrics)
		jni_delete_local_ref(env, metrics)
		jni_delete_local_ref(env, res)
		if g_android.density == 0 do g_android.density = 1
	}
	return int(dp * f64(g_android.density) + 0.5)
}

// A Color as the int android.graphics.Color / GradientDrawable / Paint take.
android_argb :: proc "contextless" (c: Color) -> int {
	return int(i32(color_argb(c)))
}

// stdout/stderr go nowhere on Android; pipe them into logcat (tag "nv").
@(private)
stdout_to_logcat :: proc "contextless" () {
	fds: [2]posix.FD
	if posix.pipe(&fds) != .OK do return
	posix.dup2(fds[1], 1)
	posix.dup2(fds[1], 2)
	// Raw pthread: core:thread needs pthread_setcancelstate, which bionic lacks.
	tid: posix.pthread_t
	posix.pthread_create(&tid, nil, logcat_pump, rawptr(uintptr(fds[0])))
	posix.pthread_detach(tid)
}

@(private)
logcat_pump :: proc "c" (arg: rawptr) -> rawptr {
	fd := posix.FD(uintptr(arg))
	buf: [1024]byte
	for {
		n := posix.read(fd, &buf[0], len(buf) - 1)
		if n <= 0 do return nil
		if buf[n - 1] == '\n' do n -= 1
		buf[n] = 0
		__android_log_write(ANDROID_LOG_INFO, "nv", cstring(&buf[0]))
	}
}

// A global ref to `obj` that the current scope deletes when it dies: every widget's views,
// listeners and Paints, so a popped page's Java objects become collectable.
@(private)
android_own_ref :: proc(env: JNI_Env, obj: jobject) -> jobject {
	ref := jni_new_global_ref(env, obj)
	scope_on_dispose(android_release_ref, rawptr(ref))
	return ref
}

@(private)
android_release_ref :: proc(data: rawptr) {
	jni_delete_global_ref(g_android.env, jobject(data))
}

// The Activity finishes; its onDestroy runs the quit handler (nativeOnFinish).
@(private)
_quit :: proc() {
	if g_android.activity != nil do activity_finish(g_android.env, g_android.activity)
}
