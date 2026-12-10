package nv;

import android.content.Context;
import android.graphics.Typeface;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ArrayAdapter;
import android.widget.TextView;

// A Select's Spinner adapter: the options as the platform's spinner items, in the Select's style.
public final class NvSelectAdapter extends ArrayAdapter<String> {
    private float size;      // sp, 0 keeps the item's
    private int color;       // 0 keeps the item's
    private Typeface typeface;

    public NvSelectAdapter(Context ctx) {
        super(ctx, android.R.layout.simple_spinner_item);
        setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
    }

    void style(float size, int color, Typeface typeface) {
        this.size = size;
        this.color = color;
        this.typeface = typeface;
    }

    void option(String title) { add(title); }

    @Override
    public View getView(int position, View convert, ViewGroup parent) {
        return styled(super.getView(position, convert, parent), true);
    }

    @Override
    public View getDropDownView(int position, View convert, ViewGroup parent) {
        return styled(super.getDropDownView(position, convert, parent), false);
    }

    // The color only on the shown item: the drop-down's rows are on the popup's own background.
    private View styled(View v, boolean shown) {
        if (!(v instanceof TextView)) return v;
        TextView tv = (TextView) v;
        if (size > 0) tv.setTextSize(size);
        if (typeface != null) tv.setTypeface(typeface);
        if (shown && color != 0) tv.setTextColor(color);
        return v;
    }
}
