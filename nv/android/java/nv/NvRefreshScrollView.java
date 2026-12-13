package nv;

import android.content.Context;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.widget.ScrollView;

// A Scroll with on_refresh (scroll_android.odin): a drag that goes down past the touch slop while the
// content is at its top is the pull's from then on (a row under the finger gets a cancel, the
// ScrollView never sees it), reported in pixels below where it began. As SwipeRefreshLayout, it
// follows the newest finger, and the one left when that lifts, without a jump (downY moves along).
public final class NvRefreshScrollView extends ScrollView {
    private final long handle;
    private final int slop;
    private boolean top, pulling;
    private int active = -1; // the finger followed
    private float downY;

    public NvRefreshScrollView(Context context, long handle) {
        super(context);
        this.handle = handle;
        slop = ViewConfiguration.get(context).getScaledTouchSlop();
    }

    private float activeY(MotionEvent e) {
        int i = e.findPointerIndex(active);
        return e.getY(i < 0 ? 0 : i);
    }

    // Follows finger `index` from now on, the distance so far kept.
    private void follow(MotionEvent e, int index) {
        downY += e.getY(index) - activeY(e);
        active = e.getPointerId(index);
    }

    // True while the pull has the gesture.
    private boolean track(MotionEvent e) {
        switch (e.getActionMasked()) {
        case MotionEvent.ACTION_DOWN:
            top = getScrollY() == 0;
            pulling = false;
            active = e.getPointerId(0);
            downY = e.getY(0);
            return false;
        case MotionEvent.ACTION_POINTER_DOWN:
            follow(e, e.getActionIndex());
            return pulling;
        case MotionEvent.ACTION_POINTER_UP:
            if (e.getPointerId(e.getActionIndex()) == active) follow(e, e.getActionIndex() == 0 ? 1 : 0);
            return pulling;
        case MotionEvent.ACTION_MOVE:
            float dy = activeY(e) - downY;
            if (!pulling && top && getScrollY() == 0 && dy > slop) {
                pulling = true;
                if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
            }
            if (pulling) nativePull(handle, 1, dy);
            return pulling;
        case MotionEvent.ACTION_UP:
        case MotionEvent.ACTION_CANCEL:
            boolean was = pulling;
            pulling = top = false;
            if (was) nativePull(handle, e.getActionMasked() == MotionEvent.ACTION_UP ? 2 : 3, activeY(e) - downY);
            return was;
        }
        return pulling;
    }

    @Override public boolean onInterceptTouchEvent(MotionEvent e) {
        return track(e) || super.onInterceptTouchEvent(e);
    }

    @Override public boolean onTouchEvent(MotionEvent e) {
        boolean was = pulling;
        if (track(e) || was) return true;
        return super.onTouchEvent(e);
    }

    // kind: 1 move, 2 up, 3 cancel.
    private static native void nativePull(long handle, int kind, float dy);
}
