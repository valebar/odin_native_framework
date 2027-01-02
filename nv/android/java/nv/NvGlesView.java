package nv;

import android.content.Context;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.view.Display;
import android.view.Surface;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.widget.FrameLayout;

// Canvas.gles: an OpenGL ES 3 surface with the NvCanvasView over it. The canvas's onDraw runs between
// begin() and end(), on the UI thread. The context lives as long as the canvas, the surface only
// while the view is on the screen.
public final class NvGlesView extends FrameLayout implements SurfaceHolder.Callback {
    private static final int OPENGL_ES3_BIT = 0x40;
    private static final int[] NONE = {EGL14.EGL_NONE};

    private final View canvas;
    private final SurfaceView under;
    private final EGLDisplay display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
    private EGLConfig config;
    private EGLContext context = EGL14.EGL_NO_CONTEXT;
    private EGLSurface surface = EGL14.EGL_NO_SURFACE;
    private boolean ready; // the SurfaceView has its surface
    private final int[] width = {0}, height = {0}; // the surface's

    public NvGlesView(Context c, View canvas) {
        super(c);
        this.canvas = canvas;
        setFocusable(false); // clickable as an overlay's child; the canvas takes the keys
        under = new SurfaceView(c);
        under.getHolder().addCallback(this);
        addView(under, LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT);
        addView(canvas, LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT);
    }

    // Makes the surface current, cleared and with its viewport; else no context is, and false.
    boolean begin() {
        if (ready && surface == EGL14.EGL_NO_SURFACE && start()) {
            surface = EGL14.eglCreateWindowSurface(display, config, under.getHolder(), NONE, 0);
            EGL14.eglQuerySurface(display, surface, EGL14.EGL_WIDTH, width, 0);
            EGL14.eglQuerySurface(display, surface, EGL14.EGL_HEIGHT, height, 0);
        }
        if (surface == EGL14.EGL_NO_SURFACE || !EGL14.eglMakeCurrent(display, surface, surface, context)) {
            leave();
            return false;
        }
        GLES20.glViewport(0, 0, width[0], height[0]);
        GLES20.glClearColor(0, 0, 0, 1);
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);
        return true;
    }

    void end() {
        EGL14.eglSwapBuffers(display, surface);
    }

    // The canvas goes, and all that was made in its context.
    void release() {
        drop();
        if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context);
        context = EGL14.EGL_NO_CONTEXT;
        ready = false;
    }

    private boolean start() {
        if (context != EGL14.EGL_NO_CONTEXT) return true;
        EGLConfig[] found = {null};
        int[] n = {0}, version = {0, 0};
        int[] wanted = {EGL14.EGL_RENDERABLE_TYPE, OPENGL_ES3_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
                EGL14.EGL_RED_SIZE, 8, EGL14.EGL_GREEN_SIZE, 8, EGL14.EGL_BLUE_SIZE, 8, EGL14.EGL_NONE};
        if (!EGL14.eglInitialize(display, version, 0, version, 1)
                || !EGL14.eglChooseConfig(display, wanted, 0, found, 0, 1, n, 0) || n[0] < 1) return false;
        config = found[0];
        context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT,
                new int[] {EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE}, 0);
        return context != EGL14.EGL_NO_CONTEXT;
    }

    private void leave() {
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
    }

    private void drop() {
        if (surface == EGL14.EGL_NO_SURFACE) return;
        leave();
        EGL14.eglDestroySurface(display, surface);
        surface = EGL14.EGL_NO_SURFACE;
    }

    // Asks the screen for the canvas's rate, or for its most: a game that asks for nothing gets 60 (Android 15).
    void askRate() {
        Display d = getDisplay();
        if (!ready || d == null) return;
        float asked = ((NvCanvasView) canvas).rate;
        if (asked <= 0) for (Display.Mode m : d.getSupportedModes()) asked = Math.max(asked, m.getRefreshRate());
        under.getHolder().getSurface().setFrameRate(asked, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT, Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS);
    }

    @Override
    public void surfaceCreated(SurfaceHolder h) {
        ready = true;
        askRate();
    }

    // Also once after surfaceCreated. The next draw makes an EGL surface of the new size.
    @Override
    public void surfaceChanged(SurfaceHolder h, int format, int w, int height) {
        drop();
        canvas.invalidate();
    }

    @Override
    public void surfaceDestroyed(SurfaceHolder h) {
        ready = false;
        drop();
    }
}
