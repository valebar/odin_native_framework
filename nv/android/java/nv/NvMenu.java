package nv;

import android.app.Activity;
import android.content.res.TypedArray;
import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.ForegroundColorSpan;
import android.view.Menu;
import android.view.MenuItem;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.PopupMenu;
import java.util.ArrayList;

// A popup menu (controls_android.odin): a PopupMenu anchored on a transparent View laid over the
// target's area in the decor view. It answers once, posted, with the picked item or -1 (a click is
// followed by a dismissal); after close() it answers nothing. `handle` is a ^Menu_State.
public final class NvMenu implements PopupMenu.OnMenuItemClickListener, PopupMenu.OnDismissListener {
    private static final int DESTRUCTIVE = 0xFFE53935;

    private final Activity activity;
    private final long handle;
    private final ArrayList<CharSequence> titles = new ArrayList<>();
    private final ArrayList<Boolean> enabled = new ArrayList<>();
    private final ArrayList<Boolean> checked = new ArrayList<>();
    private ViewGroup decor;
    private View anchor;
    private PopupMenu popup;
    private int picked = -1;
    private boolean done;

    public NvMenu(Activity a, long handle) {
        this.activity = a;
        this.handle = handle;
    }

    // A disabled item's title is faded too: the popup's theme may not grey it.
    void add(String title, boolean destructive, boolean disabled, boolean check) {
        CharSequence t = title;
        int color = destructive ? DESTRUCTIVE : 0;
        if (disabled) color = ((color != 0 ? color : textColor()) & 0xFFFFFF) | 0x61000000;
        if (color != 0) {
            SpannableString s = new SpannableString(title);
            s.setSpan(new ForegroundColorSpan(color), 0, s.length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
            t = s;
        }
        titles.add(t);
        enabled.add(!disabled);
        checked.add(check);
    }

    private int textColor() {
        TypedArray a = activity.obtainStyledAttributes(new int[]{android.R.attr.textColorPrimary});
        int c = a.getColor(0, 0xFF000000);
        a.recycle();
        return c;
    }

    // Shows it at (x, y, width, height), px in `target`, once the target is laid out.
    void show(View target, int x, int y, int width, int height) {
        decor = (ViewGroup) activity.getWindow().getDecorView();
        decor.post(() -> {
            if (done) return;
            int[] at = new int[2], origin = new int[2];
            target.getLocationInWindow(at);
            decor.getLocationInWindow(origin);
            anchor = new View(activity);
            anchor.setAlpha(0);
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(Math.max(width, 1), Math.max(height, 1));
            lp.leftMargin = at[0] - origin[0] + x;
            lp.topMargin = at[1] - origin[1] + y;
            decor.addView(anchor, lp);
            anchor.post(this::popUp);
        });
    }

    private void popUp() {
        if (done) return;
        popup = new PopupMenu(activity, anchor);
        Menu m = popup.getMenu();
        for (int i = 0; i < titles.size(); i++) {
            MenuItem it = m.add(0, i, i, titles.get(i)).setEnabled(enabled.get(i));
            if (checked.get(i)) it.setCheckable(true).setChecked(true);
        }
        popup.setOnMenuItemClickListener(this);
        popup.setOnDismissListener(this);
        popup.show();
    }

    @Override
    public boolean onMenuItemClick(MenuItem item) {
        picked = item.getItemId();
        return true;
    }

    @Override
    public void onDismiss(PopupMenu m) {
        removeAnchor();
        decor.post(() -> {
            if (done) return;
            done = true;
            nativeOnMenu(handle, picked);
        });
    }

    // Takes it down without an answer.
    void close() {
        done = true;
        if (popup != null) popup.dismiss();
        removeAnchor();
    }

    private void removeAnchor() {
        if (anchor == null) return;
        decor.removeView(anchor);
        anchor = null;
    }

    private static native void nativeOnMenu(long handle, int index);
}
