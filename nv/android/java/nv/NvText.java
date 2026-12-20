package nv;

import android.text.SpannableString;
import android.text.Spanned;
import android.text.style.LineHeightSpan;
import android.widget.TextView;

// Label text with a line height (Text_Style.line_height): every line `height` px high, the font's
// ascent and descent scaled to fill it (LineHeightSpan.Standard), the first and last lines too,
// which TextView.setLineHeight leaves at the font's height. A Spanned text keeps its spans.
public final class NvText {
    static void setText(TextView tv, CharSequence text, int height) {
        SpannableString s = new SpannableString(text);
        s.setSpan(new LineHeightSpan.Standard(height), 0, s.length(), Spanned.SPAN_INCLUSIVE_INCLUSIVE);
        tv.setText(s);
    }
}
