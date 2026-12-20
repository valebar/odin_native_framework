package nv;

import android.content.Context;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.ViewConfiguration;
import android.widget.ScrollView;

// A Scroll's ScrollView (scroll_android.odin); `handle` is a ^Scroll_State. Odin hears of every
// offset change (nativeScrolled): at once, or on the next frame when a fling's computeScroll or a
// layout made it, so Odin never lays out while Android draws or lays out. As `flags` ask, Odin's
// scroll_press follows the primary press (nativePress): the barrier may swallow it (no child sees
// it, the ScrollView still scrolls for it), and hdrag may take one that goes sideways first, before
// the ScrollView's slop down and with no child claiming it (the views under it get a cancel, then
// nothing more of the touch); and a sideways wheel.
public class NvScrollView extends ScrollView {
    static final int HDRAG = 1, HWHEEL = 2, BARRIER = 4;
    private static final int NONE = 0, WATCH = 1, TAKEN = 2, DONE = 3; // DONE: taken, its finger lifted
    private static final int DOWN = 0, MOVE = 1, UP = 2, CANCEL = 3; // Pointer
    private static final int V_WATCH = 1, V_SWALLOW = 2, V_TAKE = 3; // Press_Verdict (0 Pass, 4 Held)
    final long handle;
    final int slop; // the system's touch slop, px
    private final int flags;
    private int wanted = -1; // setOffset's, until the pending layout
    private int reported; // the offset Odin last heard of
    private boolean computing, posted;
    private boolean swallow, claimed;
    private int drag = NONE, dragId;
    private float downY, lastX, lastY;
    private final Runnable later = () -> {
        posted = false;
        if (isAttachedToWindow()) report();
    };

    public NvScrollView(Context context, long handle, int flags) {
        super(context);
        this.handle = handle;
        this.flags = flags;
        slop = ViewConfiguration.get(context).getScaledTouchSlop();
    }

    // Scrolls to y px, after the pending layout if there is one: a ScrollView clamps to the content
    // it has laid out.
    public void setOffset(int y) {
        if (isLayoutRequested() || (getChildCount() > 0 && getChildAt(0).isLayoutRequested())) {
            wanted = y;
            return;
        }
        wanted = -1;
        scrollTo(0, y);
    }

    // The offset in px, a setOffset waiting for the layout counted (Odin lays out against it).
    public int offset() { return wanted >= 0 ? wanted : getScrollY(); }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
        super.onLayout(changed, l, t, r, b);
        if (wanted < 0) return;
        int y = wanted;
        wanted = -1;
        scrollTo(0, y);
    }

    private void report() {
        int y = getScrollY();
        if (y == reported) return;
        reported = y;
        nativeScrolled(handle);
    }

    @Override
    protected void onScrollChanged(int l, int t, int oldl, int oldt) {
        super.onScrollChanged(l, t, oldl, oldt);
        if (!computing && !isInLayout()) {
            report();
        } else if (!posted) {
            posted = true;
            postOnAnimation(later);
        }
    }

    @Override
    public void computeScroll() {
        computing = true;
        super.computeScroll();
        computing = false;
    }

    @Override
    protected void onDetachedFromWindow() {
        removeCallbacks(later);
        posted = false;
        super.onDetachedFromWindow();
    }

    // A child that handles the drag itself (a slider, a nested scroll) keeps it.
    @Override
    public void requestDisallowInterceptTouchEvent(boolean disallow) {
        if (disallow) claimed = true;
        super.requestDisallowInterceptTouchEvent(disallow);
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
        int action = e.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
            if (drag == TAKEN) nativePress(handle, CANCEL, lastX, lastY, false); // its end never came
            swallow = claimed = false;
            drag = NONE;
            boolean primary = (e.getButtonState() & ~MotionEvent.BUTTON_PRIMARY) == 0; // a touch has none
            if (primary && (flags & (BARRIER | HDRAG)) != 0) {
                dragId = e.getPointerId(0);
                lastX = e.getX();
                downY = lastY = e.getY();
                int v = nativePress(handle, DOWN, lastX, lastY, false);
                swallow = v == V_SWALLOW;
                if (v == V_WATCH) drag = WATCH;
            }
        } else if (drag >= TAKEN) {
            int i = e.findPointerIndex(dragId);
            if (i >= 0) {
                lastX = e.getX(i);
                lastY = e.getY(i);
            }
            if (drag == TAKEN) {
                if (action == MotionEvent.ACTION_MOVE && i >= 0) {
                    nativePress(handle, MOVE, lastX, lastY, false);
                } else if (dragLifts(e, action)) {
                    nativePress(handle, action == MotionEvent.ACTION_CANCEL ? CANCEL : UP, lastX, lastY, false);
                    drag = DONE;
                }
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) drag = NONE;
            return true; // the rest of the touch is the hdrag's
        } else if (drag == WATCH) {
            if (action == MotionEvent.ACTION_MOVE) {
                if (watch(e)) return true;
            } else if (dragLifts(e, action)) {
                drag = NONE;
                nativePress(handle, action == MotionEvent.ACTION_CANCEL ? CANCEL : UP, lastX, lastY, false);
            }
        }
        return super.dispatchTouchEvent(e);
    }

    // The touch ends, or the watched finger lifts.
    private boolean dragLifts(MotionEvent e, int action) {
        return action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL
                || (action == MotionEvent.ACTION_POINTER_UP && e.getPointerId(e.getActionIndex()) == dragId);
    }

    // A move of the watched press; true once hdrag took it (the views under it have a cancel).
    private boolean watch(MotionEvent e) {
        int i = e.findPointerIndex(dragId);
        if (i < 0) return false;
        lastX = e.getX(i);
        lastY = e.getY(i);
        int v = nativePress(handle, MOVE, lastX, lastY, claimed || Math.abs(lastY - downY) > slop); // the child's, or the ScrollView's
        if (v != V_TAKE) {
            if (v != V_WATCH) drag = NONE;
            return false;
        }
        drag = TAKEN;
        if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(true);
        MotionEvent c = MotionEvent.obtain(e);
        c.setAction(MotionEvent.ACTION_CANCEL);
        super.dispatchTouchEvent(c);
        c.recycle();
        return true;
    }

    @Override
    public boolean onInterceptTouchEvent(MotionEvent e) {
        return super.onInterceptTouchEvent(e) || swallow;
    }

    // A sideways wheel or touchpad scroll; Odin returns false when hwheel leaves it.
    @Override
    public boolean onGenericMotionEvent(MotionEvent e) {
        if ((flags & HWHEEL) != 0 && e.isFromSource(InputDevice.SOURCE_CLASS_POINTER) && e.getActionMasked() == MotionEvent.ACTION_SCROLL) {
            float h = e.getAxisValue(MotionEvent.AXIS_HSCROLL), v = e.getAxisValue(MotionEvent.AXIS_VSCROLL);
            if (Math.abs(h) > Math.abs(v) && nativeHwheel(handle, e.getX(), e.getY(), h)) return true;
        }
        return super.onGenericMotionEvent(e);
    }

    private static native void nativeScrolled(long handle);
    // kind: Pointer's order (DOWN..CANCEL); the verdict: Press_Verdict's.
    private static native int nativePress(long handle, int kind, float x, float y, boolean scrolled);
    private static native boolean nativeHwheel(long handle, float x, float y, float h);
}
