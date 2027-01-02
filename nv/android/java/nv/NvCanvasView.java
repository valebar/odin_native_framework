package nv;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.Choreographer;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;

// Custom-drawn view; onDraw, touches, two fingers' pinch (with their turn) and the mouse wheel go to
// Odin. `handle` is a ^Canvas_State. With `keys` (on_key) it is focusable, takes the focus on a
// touch or focus(), and hands its keys to Odin; the ones Odin leaves go on as usual. A `passive`
// one (no pointer, scroll, pinch or key) takes no touch: the view under it gets it.
public final class NvCanvasView extends View implements Choreographer.FrameCallback {
    private final long handle;
    private final boolean keys, passive;
    private boolean focusWanted; // focus() before it was attached
    private final ScaleGestureDetector pinch;
    private float span0, spanY0; // the pinch's spans when it began
    private double angle = Double.NaN, lastAngle, turn; // the first two pointers' angle; the pinch's turn (degrees)
    float rate; // Canvas.frame_rate
    private boolean drawing, waiting; // inside onDraw; for doFrame
    private long seen, last; // ns: the screen's last frame, and the last one drawn for

    public NvCanvasView(Context context, long handle, boolean keys, boolean passive) {
        super(context);
        this.handle = handle;
        this.keys = keys;
        this.passive = passive;
        setFocusable(keys); // without keys also when made clickable (an overlay's child)
        if (keys) {
            setFocusableInTouchMode(true);
            setDefaultFocusHighlightEnabled(false);
        }
        pinch = new ScaleGestureDetector(context, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override public boolean onScaleBegin(ScaleGestureDetector d) {
                span0 = d.getCurrentSpan();
                spanY0 = d.getCurrentSpanY();
                lastAngle = angle;
                turn = 0;
                nativeOnScale(NvCanvasView.this.handle, 0, 1, 1, d.getFocusX(), d.getFocusY(), 0);
                return true;
            }
            @Override public boolean onScale(ScaleGestureDetector d) {
                nativeOnScale(NvCanvasView.this.handle, 1, span0 > 0 ? d.getCurrentSpan() / span0 : 1,
                        spanY0 > 0 ? d.getCurrentSpanY() / spanY0 : 1, d.getFocusX(), d.getFocusY(), (float) turned());
                return true;
            }
            @Override public void onScaleEnd(ScaleGestureDetector d) {
                nativeOnScale(NvCanvasView.this.handle, 2, span0 > 0 ? d.getCurrentSpan() / span0 : 1,
                        spanY0 > 0 ? d.getCurrentSpanY() / spanY0 : 1, d.getFocusX(), d.getFocusY(), (float) turned());
            }
        });
        pinch.setQuickScaleEnabled(false); // a double tap stays the app's
    }

    @Override
    protected void onDraw(Canvas c) {
        drawing = true;
        nativeOnDraw(handle, c, getWidth(), getHeight());
        drawing = false;
    }

    // At the screen's next frame; asked for inside onDraw, when it is its turn by `wanted` a second (0: always).
    void redraw(float wanted) {
        if (wanted != rate) {
            rate = wanted;
            if (getParent() instanceof NvGlesView) ((NvGlesView) getParent()).askRate();
        }
        if (!drawing || rate <= 0) {
            invalidate();
        } else if (!waiting) {
            waiting = true;
            Choreographer.getInstance().postFrameCallback(this);
        }
    }

    // As nv.odin's canvas_frame_due.
    @Override
    public void doFrame(long now) {
        long between = now - seen;
        seen = now;
        if (rate > 0 && now - last + between * 0.45 < 1e9 / rate) {
            Choreographer.getInstance().postFrameCallback(this);
            return;
        }
        last = now;
        waiting = false;
        invalidate();
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        if (passive) return false;
        if (keys && e.getActionMasked() == MotionEvent.ACTION_DOWN) requestFocus();
        angle = e.getPointerCount() >= 2 ? Math.atan2(e.getY(1) - e.getY(0), e.getX(1) - e.getX(0)) : Double.NaN;
        pinch.onTouchEvent(e);
        nativeOnTouch(handle, e.getActionMasked(), e.getX(), e.getY(), e.getMetaState());
        return true;
    }

    // A mouse's wheel; Odin returns false when the canvas has no on_scroll.
    @Override
    public boolean onGenericMotionEvent(MotionEvent e) {
        if (e.isFromSource(InputDevice.SOURCE_CLASS_POINTER) && e.getActionMasked() == MotionEvent.ACTION_SCROLL
                && nativeOnScroll(handle, e.getAxisValue(MotionEvent.AXIS_HSCROLL), e.getAxisValue(MotionEvent.AXIS_VSCROLL),
                        e.getX(), e.getY(), e.getMetaState())) {
            return true;
        }
        return super.onGenericMotionEvent(e);
    }

    public void focus() {
        if (isAttachedToWindow()) requestFocus();
        else focusWanted = true;
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        if (focusWanted) {
            focusWanted = false;
            requestFocus();
        }
    }

    @Override
    public boolean onKeyDown(int code, KeyEvent e) {
        return (keys && nativeOnKey(handle, code, true, e.getMetaState())) || super.onKeyDown(code, e);
    }

    @Override
    public boolean onKeyUp(int code, KeyEvent e) {
        return (keys && nativeOnKey(handle, code, false, e.getMetaState())) || super.onKeyUp(code, e);
    }

    @Override
    protected void onFocusChanged(boolean gained, int direction, android.graphics.Rect previous) {
        super.onFocusChanged(gained, direction, previous);
        if (!gained && keys) nativeOnKeyBlur(handle);
    }

    // The turn since the pinch began, by the steps between events (clockwise on screen: y is down).
    private double turned() {
        if (Double.isNaN(angle)) return turn;
        if (!Double.isNaN(lastAngle)) {
            double d = angle - lastAngle;
            while (d > Math.PI) d -= 2 * Math.PI;
            while (d < -Math.PI) d += 2 * Math.PI;
            turn += Math.toDegrees(d);
        }
        lastAngle = angle;
        return turn;
    }

    private static final Path polyline = new Path(); // the UI thread's, reused

    // One stroked path through the first n floats of pts (x0, y0, x1, y1, ..), with round joins;
    // the paint's join is put back, since rects keep theirs.
    static void strokePolyline(Canvas c, float[] pts, int n, Paint paint) {
        Path p = polyline;
        p.rewind();
        p.moveTo(pts[0], pts[1]);
        for (int i = 2; i + 1 < n; i += 2) p.lineTo(pts[i], pts[i + 1]);
        Paint.Join join = paint.getStrokeJoin();
        paint.setStrokeJoin(Paint.Join.ROUND);
        c.drawPath(p, paint);
        paint.setStrokeJoin(join);
    }

    // The closed polygon through the first n floats of pts, filled with paint (non-zero winding).
    static void fillPolygon(Canvas c, float[] pts, int n, Paint paint) {
        Path p = polyline;
        p.rewind();
        p.moveTo(pts[0], pts[1]);
        for (int i = 2; i + 1 < n; i += 2) p.lineTo(pts[i], pts[i + 1]);
        p.close();
        c.drawPath(p, paint);
    }

    private static native void nativeOnDraw(long handle, Canvas c, int width, int height);
    private static native void nativeOnTouch(long handle, int action, float x, float y, int meta);
    private static native boolean nativeOnScroll(long handle, float h, float v, float x, float y, int meta);
    private static native boolean nativeOnKey(long handle, int code, boolean down, int meta);
    private static native void nativeOnKeyBlur(long handle);
    private static native void nativeOnScale(long handle, int phase, float scale, float vscale, float fx, float fy, float rotation);
}
