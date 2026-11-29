package nv;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;

// Downloads for Odin (bitmap_fetch, http_get): on a thread of their own (Android forbids the
// network on the UI thread), the status and body delivered back on the UI thread; and the APK's
// assets. `req` is a ^Fetch.
public final class NvFetch {
    private static final Handler main = new Handler(Looper.getMainLooper());

    // `userAgent` "" for the platform's, `timeoutMs` 0 for none.
    static void start(long req, String url, String userAgent, int timeoutMs) {
        new Thread(() -> {
            int[] status = {0};
            byte[] data = download(url, userAgent, timeoutMs, status);
            main.post(() -> nativeOnFetch(req, status[0], data));
        }, "nv-fetch").start();
    }

    // Opens `url` with the app registered for it (a browser); false when there is none.
    static boolean openUrl(android.app.Activity a, String url) {
        try {
            a.startActivity(new android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse(url)));
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    // Starts the settings screen `action`, for this app's package when `forApp`; false when none answers.
    static boolean openSettings(android.app.Activity a, String action, boolean forApp) {
        try {
            android.content.Intent i = new android.content.Intent(action);
            if (forApp) i.setData(android.net.Uri.fromParts("package", a.getPackageName(), null));
            a.startActivity(i);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    static boolean copyText(android.app.Activity a, String text) {
        android.content.ClipboardManager cm = (android.content.ClipboardManager) a.getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm == null) return false;
        cm.setPrimaryClip(android.content.ClipData.newPlainText("text", text));
        return true;
    }

    static byte[] readAsset(Context context, String name) {
        try (InputStream in = context.getAssets().open(name)) {
            return readAll(in);
        } catch (IOException e) {
            return null;
        }
    }

    // The body (an error's too), status[0] the HTTP status (0 without a response).
    private static byte[] download(String url, String userAgent, int timeoutMs, int[] status) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setInstanceFollowRedirects(true);
            if (userAgent != null && !userAgent.isEmpty()) c.setRequestProperty("User-Agent", userAgent);
            c.setConnectTimeout(timeoutMs > 0 ? Math.min(timeoutMs, 5000) : 5000);
            if (timeoutMs > 0) c.setReadTimeout(timeoutMs);
            int code = c.getResponseCode();
            InputStream in = code >= 400 ? c.getErrorStream() : c.getInputStream();
            byte[] body = in == null ? new byte[0] : readAll(in);
            if (in != null) in.close();
            status[0] = code;
            return body;
        } catch (Exception e) { // any failure still reaches nativeOnFetch, which frees the request
            status[0] = 0;
            return null;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    private static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[16 * 1024];
        for (int n; (n = in.read(buf)) > 0; ) out.write(buf, 0, n);
        return out.toByteArray();
    }

    private static native void nativeOnFetch(long req, int status, byte[] data);
}
