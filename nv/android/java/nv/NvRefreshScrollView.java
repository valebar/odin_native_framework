package nv;

import android.content.Context;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.widget.ScrollView;

// A Scroll with on_refresh (scroll_android.odin): a drag that goes down past the touch slop while the
// content is at its top is the pull's from then on (a row under the finger gets a cancel, the
// ScrollView never sees it), reported in pixels below where the finger went down.
public final class NvRefreshScrollView extends ScrollView {
    private final long handle;
    private final int slop;
    private boolean top, pulling, taken; // taken: a pull another finger cancelled, until the touch ends
    private float downY;

    public NvRefreshScrollView(Context context, long handle) {
        super(context);
        this.handle = handle;
        slop = ViewConfiguration.get(context).getScaledTouchSlop();
    }

    // True while the pull has the gesture.
    private boolean follow(MotionEvent e) {
        switch (e.getActionMasked()) {
        case MotionEvent.ACTION_DOWN:
            top = getScrollY() == 0;
            pulling = taken = false;
            downY = e.getY();
            return false;
        case MotionEvent.ACTION_POINTER_DOWN: // a second finger: no pull for this touch
            top = false;
            if (pulling) {
                pulling = false;
                taken = true;
                nativePull(handle, 3, 0);
            }
            return taken;
        case MotionEvent.ACTION_MOVE:
            if (taken) return true;
            float dy = e.getY() - downY;
            if (!pulling && top && getScrollY() == 0 && dy > slop) {
                pulling = true;
                if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
            }
            if (pulling) nativePull(handle, 1, dy);
            return pulling;
        case MotionEvent.ACTION_UP:
        case MotionEvent.ACTION_CANCEL:
            boolean was = pulling || taken;
            if (taken) {
                pulling = top = taken = false;
                return true;
            }
            pulling = top = false;
            if (was) nativePull(handle, e.getActionMasked() == MotionEvent.ACTION_UP ? 2 : 3, e.getY() - downY);
            return was;
        }
        return pulling || taken;
    }

    @Override public boolean onInterceptTouchEvent(MotionEvent e) {
        return follow(e) || super.onInterceptTouchEvent(e);
    }

    @Override public boolean onTouchEvent(MotionEvent e) {
        boolean was = pulling || taken;
        if (follow(e) || was) return true;
        return super.onTouchEvent(e);
    }

    // kind: 1 move, 2 up, 3 cancel.
    private static native void nativePull(long handle, int kind, float dy);
}
