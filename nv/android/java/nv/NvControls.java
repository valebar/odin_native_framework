package nv;

import android.content.res.ColorStateList;
import android.view.View;
import android.widget.AdapterView;
import android.widget.CompoundButton;
import android.widget.SeekBar;
import android.widget.Switch;

// Forwards the stock controls' events to Odin (controls_android.odin): a Switch / CheckBox /
// RadioButton flip, a Spinner pick, a SeekBar drag and a segment's click (`index`). `handle` is the
// control's state.
public final class NvControls implements CompoundButton.OnCheckedChangeListener,
        AdapterView.OnItemSelectedListener, SeekBar.OnSeekBarChangeListener, View.OnClickListener {
    private final long handle;
    private final int index;
    private boolean tracking;

    public NvControls(long handle, int index) {
        this.handle = handle;
        this.index = index;
    }

    @Override public void onCheckedChanged(CompoundButton b, boolean checked) { nativeOnToggle(handle, checked); }

    // Also fires for setSelection and the first layout: the core drops what it already has.
    @Override public void onItemSelected(AdapterView<?> parent, View v, int position, long id) { nativeOnSelect(handle, position); }
    @Override public void onNothingSelected(AdapterView<?> parent) {}

    // A drag's moves, then its end; a change without a touch (a key) ends at once.
    @Override
    public void onProgressChanged(SeekBar sb, int progress, boolean fromUser) {
        if (fromUser) nativeOnSlide(handle, progress, !tracking);
    }
    @Override public void onStartTrackingTouch(SeekBar sb) { tracking = true; }
    @Override
    public void onStopTrackingTouch(SeekBar sb) {
        tracking = false;
        nativeOnSlide(handle, sb.getProgress(), true);
    }

    @Override public void onClick(View v) { nativeOnSegment(handle, index); }

    // The accent where the control is on (a Switch's thumb and track, a CheckBox's box, a
    // RadioButton's circle, a SeekBar), faded while disabled.
    static void tint(View v, int accent) {
        if (v instanceof Switch) {
            Switch s = (Switch) v;
            s.setThumbTintList(checked(accent, 0xFFECECEC));
            s.setTrackTintList(checked((accent & 0xFFFFFF) | 0x80000000, 0x42808080));
        } else if (v instanceof CompoundButton) { // CheckBox, RadioButton
            ((CompoundButton) v).setButtonTintList(checked(accent, 0x8A808080));
        } else if (v instanceof SeekBar) {
            SeekBar s = (SeekBar) v;
            s.setThumbTintList(checked(accent, accent));
            s.setProgressTintList(checked(accent, accent));
        }
    }

    private static ColorStateList checked(int on, int off) {
        int enabled = android.R.attr.state_enabled, checked = android.R.attr.state_checked;
        return new ColorStateList(new int[][]{{-enabled, checked}, {-enabled}, {checked}, {}},
                new int[]{faded(on), faded(off), on, off});
    }

    private static int faded(int c) { return (c & 0xFFFFFF) | (((c >>> 24) * 0x61 / 0xFF) << 24); }

    private static native void nativeOnToggle(long handle, boolean on);
    private static native void nativeOnSelect(long handle, int index);
    private static native void nativeOnSlide(long handle, int progress, boolean end);
    private static native void nativeOnSegment(long handle, int index);
}
