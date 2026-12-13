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

    // `userAgent` "" for the platform's, `timeoutMs` 0 for none; `method` "" for GET, `headers`
    // "Name: value" lines each ended by '\n', `body` null for none.
    static void start(long req, String url, String userAgent, int timeoutMs, String method, String headers, byte[] body) {
        new Thread(() -> {
            int[] status = {0};
            byte[] data = download(url, userAgent, timeoutMs, method, headers, body, status);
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
    private static byte[] download(String url, String userAgent, int timeoutMs, String method, String headers, byte[] body, int[] status) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(url).openConnection();
            c.setInstanceFollowRedirects(true);
            if (userAgent != null && !userAgent.isEmpty()) c.setRequestProperty("User-Agent", userAgent);
            c.setConnectTimeout(timeoutMs > 0 ? Math.min(timeoutMs, 5000) : 5000);
            if (timeoutMs > 0) c.setReadTimeout(timeoutMs);
            if (method != null && !method.isEmpty()) setMethod(c, method);
            if (headers != null) {
                for (String line : headers.split("\n")) {
                    int colon = line.indexOf(": ");
                    if (colon > 0) c.setRequestProperty(line.substring(0, colon), line.substring(colon + 2));
                }
            }
            boolean sends = body != null && body.length > 0
                    || "POST".equals(method) || "PUT".equals(method) || "PATCH".equals(method);
            if (sends) {
                byte[] out = body != null ? body : new byte[0];
                c.setDoOutput(true);
                c.setFixedLengthStreamingMode(out.length);
                try (java.io.OutputStream os = c.getOutputStream()) { os.write(out); }
            }
            int code = c.getResponseCode();
            InputStream in = code >= 400 ? c.getErrorStream() : c.getInputStream();
            byte[] data = in == null ? new byte[0] : readAll(in);
            if (in != null) in.close();
            status[0] = code;
            return data;
        } catch (Exception e) { // any failure still reaches nativeOnFetch, which frees the request
            status[0] = 0;
            return null;
        } finally {
            if (c != null) c.disconnect();
        }
    }

    // A method HttpURLConnection refuses goes as a POST with X-HTTP-Method-Override.
    private static void setMethod(HttpURLConnection c, String method) throws IOException {
        try {
            c.setRequestMethod(method);
        } catch (java.net.ProtocolException e) {
            c.setRequestMethod("POST");
            c.setRequestProperty("X-HTTP-Method-Override", method);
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
