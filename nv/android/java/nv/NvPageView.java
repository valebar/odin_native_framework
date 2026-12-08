package nv;

import android.content.Context;
import android.view.ViewTreeObserver;

// A page's host (the Activity's content): an NvHolderView that reports its size to Odin
// (`handle` is a ^Page_State) before a frame at that size is drawn. A new size cancels the draw
// (onPreDraw returns false), so the layout Odin's answer asks for runs first; reporting from
// onLayout would request a layout during layout.
public final class NvPageView extends NvHolderView implements ViewTreeObserver.OnPreDrawListener {
    private final long handle;
    private ViewTreeObserver observer;
    private int reportedWidth = -1, reportedHeight = -1;

    public NvPageView(Context context, long handle) {
        super(context);
        this.handle = handle;
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        observer = getViewTreeObserver();
        observer.addOnPreDrawListener(this);
    }

    @Override
    protected void onDetachedFromWindow() {
        if (observer != null && observer.isAlive()) observer.removeOnPreDrawListener(this);
        observer = null;
        super.onDetachedFromWindow();
    }

    @Override
    public boolean onPreDraw() {
        int w = getWidth(), h = getHeight();
        if (w == reportedWidth && h == reportedHeight) return true;
        reportedWidth = w;
        reportedHeight = h;
        if (w <= 0 || h <= 0) return true;
        nativeOnSize(handle, w, h);
        return false;
    }

    private static native void nativeOnSize(long handle, int width, int height);
}
