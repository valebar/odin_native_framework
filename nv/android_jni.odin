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
