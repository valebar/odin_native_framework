package nv;

import android.content.Context;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

// The ActionBar's custom view: the page's leading view (nv.page_set_bar_leading) at its natural
// width, centred vertically, then the title (NvTitleView) over the rest, then the page's trailing
// view (nv.page_set_bar_trailing) at its natural width at the right end, before the options menu.
public final class NvBarView extends ViewGroup {
    private final FrameLayout leading;
    private final NvTitleView title;
    private final FrameLayout trailing;

    public NvBarView(Context context) {
        super(context);
        leading = new FrameLayout(context);
        title = new NvTitleView(context);
        trailing = new FrameLayout(context);
        addView(leading);
        addView(title);
        addView(trailing);
    }

    public FrameLayout getLeading() { return leading; }

    public NvTitleView getTitle() { return title; }

    public FrameLayout getTrailing() { return trailing; }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        int w = MeasureSpec.getSize(widthSpec), h = MeasureSpec.getSize(heightSpec);
        leading.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(h, MeasureSpec.AT_MOST));
        int lw = sideWidth(leading);
        trailing.measure(MeasureSpec.makeMeasureSpec(Math.max(0, w - lw), MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(h, MeasureSpec.AT_MOST));
        int tw = sideWidth(trailing);
        title.measure(MeasureSpec.makeMeasureSpec(Math.max(0, w - lw - tw), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY));
        setMeasuredDimension(w, h);
    }

    @Override
    protected void onLayout(boolean changed, int l, int t, int r, int b) {
        int w = r - l, h = b - t, lw = sideWidth(leading), tw = sideWidth(trailing);
        int lh = Math.min(leading.getMeasuredHeight(), h), th = Math.min(trailing.getMeasuredHeight(), h);
        leading.layout(0, (h - lh) / 2, lw, (h - lh) / 2 + lh);
        trailing.layout(w - tw, (h - th) / 2, w, (h - th) / 2 + th);
        title.layout(lw, 0, Math.max(lw, w - tw), h);
        title.invalidate(); // its centring depends on where it starts
    }

    private static int sideWidth(FrameLayout side) {
        return side.getChildCount() == 0 ? 0 : side.getMeasuredWidth();
    }
}
