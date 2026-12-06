#+build linux:android
package nv

import "base:runtime"

// For an app's own JNI natives (`@(export, link_name="Java_<class>_<method>")`, called on the UI
// thread): the app's context, with nv's callback scope entered, which android_leave ends. False
// until the app's main ran and called nv.run; there is nothing to leave then.
android_enter :: proc "contextless" (env: rawptr) -> (ctx: runtime.Context, ok: bool) {
	if !g_android.main_ran || len(g_nav) == 0 do return {}, false
	g_android.env = JNI_Env(env)
	callback_enter()
	return g_android.ctx, true
}

android_leave :: proc() {
	callback_exit()
}

// For an app calling its own Java (on the UI thread: inside a callback, a post_main or a JNI
// native): the UI thread's JNIEnv and the Activity (a global ref). False before the first onCreate.
android_jni :: proc "contextless" () -> (env: rawptr, activity: rawptr, ok: bool) {
	if g_android.env == nil || g_android.activity == nil do return nil, nil, false
	return rawptr(g_android.env), rawptr(g_android.activity), true
}

// For an app's own Java that takes a Context: the UI thread's JNIEnv and the Activity, else a
// headless start's application Context (NvRuntime.startHeadless). False before either.
android_context :: proc "contextless" () -> (env: rawptr, ctx: rawptr, ok: bool) {
	c := android_context_obj()
	if g_android.env == nil || c == nil do return nil, nil, false
	return rawptr(g_android.env), rawptr(c), true
}

// Whether the app runs without an Activity yet (a headless start before the first onCreate).
android_headless :: proc "contextless" () -> bool {
	return g_android.main_ran && g_android.activity == nil
}

// An app class by its binary name ("com.example.Foo") through the app's ClassLoader, as a new
// global ref (keep it); FindClass from a post_main sees only the boot class path. nil when missing.
android_find_class :: proc "contextless" (name: cstring) -> rawptr {
	env := g_android.env
	if env == nil || g_android.loader == nil do return nil
	jname := jni_string(env, name)
	local := jni_call_object(env, g_android.loader, &jm_class_loader_load_class, jv_obj(jname))
	jni_delete_local_ref(env, jname)
	if local == nil {
		jni_check(env)
		return nil
	}
	ref := jni_new_global_ref(env, local)
	jni_delete_local_ref(env, local)
	return rawptr(ref)
}
