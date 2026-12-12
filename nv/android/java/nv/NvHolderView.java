package nv;

import android.content.Context;
import android.view.View;
import android.view.ViewGroup;

// A view whose children Odin places (nv's core layout): each child sits at the frame its
// LayoutParams carry (px, in this view), measured exactly at that size. The view itself takes the
// size its parent gives it.
public class NvHolderView extends ViewGroup {
    public NvHolderView(Context context) { super(context); }

    private int fixedWidth = -1, fixedHeight = -1;

    // The size it measures at, whatever its parent offers (a ScrollView's content: the core's).
    public void setFixedSize(int width, int height) {
        if (width == fixedWidth && height == fixedHeight) return;
        fixedWidth = width;
        fixedHeight = height;
        requestLayout();
    }

    static final class Frame extends ViewGroup.LayoutParams {
        int x, y;
        Frame() { super(0, 0); }
    }

    // `child`'s frame in its parent holder; a layout pass follows. A child of another ViewGroup is
    // left alone: its layout would not take these params.
    static void place(View child, int x, int y, int width, int height) {
        if (child.getParent() != null && !(child.getParent() instanceof NvHolderView)) return;
        ViewGroup.LayoutParams lp = child.getLayoutParams();
        Frame f = lp instanceof Frame ? (Frame) lp : new Frame();
        f.x = x;
        f.y = y;
        f.width = width;
        f.height = height;
        child.setLayoutParams(f);
    }

    // Scrolls `sv` to y px, after its next layout if one is pending: a ScrollView clamps to the
    // content it has laid out.
    static void scrollTo(final android.widget.ScrollView sv, final int y) {
        if (!sv.isLayoutRequested() && (sv.getChildCount() == 0 || !sv.getChildAt(0).isLayoutRequested())) {
            sv.scrollTo(0, y);
            return;
        }
        sv.addOnLayoutChangeListener(new View.OnLayoutChangeListener() {
            @Override
            public void onLayoutChange(View v, int l, int t, int r, int b, int ol, int ot, int or, int ob) {
                v.removeOnLayoutChangeListener(this);
                v.scrollTo(0, y);
            }
        });
    }

    @Override
    protected ViewGroup.LayoutParams generateDefaultLayoutParams() { return new Frame(); }

    @Override
    protected ViewGroup.LayoutParams generateLayoutParams(ViewGroup.LayoutParams p) { return new Frame(); }

    @Override
    protected boolean checkLayoutParams(ViewGroup.LayoutParams p) { return p instanceof Frame; }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        for (int i = 0, n = getChildCount(); i < n; i++) {
            View c = getChildAt(i);
            if (c.getVisibility() == GONE) continue;
            Frame f = (Frame) c.getLayoutParams();
            c.measure(MeasureSpec.makeMeasureSpec(f.width, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(f.height, MeasureSpec.EXACTLY));
        }
        setMeasuredDimension(fixedWidth >= 0 ? fixedWidth : getDefaultSize(0, widthSpec), fixedHeight >= 0 ? fixedHeight : getDefaultSize(0, heightSpec));
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
        for (int i = 0, n = getChildCount(); i < n; i++) {
            View c = getChildAt(i);
            if (c.getVisibility() == GONE) continue;
            Frame f = (Frame) c.getLayoutParams();
            c.layout(f.x, f.y, f.x + f.width, f.y + f.height);
        }
    }

    @Override
    public boolean shouldDelayChildPressedState() { return false; }
}
