package nv;

import android.content.Context;

/**
 * Starts the app without an Activity (a car session or a service that starts the process first):
 * the app's main runs with the application Context; the first Activity then builds the root page.
 * Main thread only. A no-op once the app runs.
 */
public final class NvRuntime {
    static {
        System.loadLibrary("app");
    }

    private NvRuntime() {}

    public static void startHeadless(Context context) {
        nativeStartHeadless(context.getApplicationContext());
    }

    private static native void nativeStartHeadless(Context appContext);
}
