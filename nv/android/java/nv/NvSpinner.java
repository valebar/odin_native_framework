package nv;

import android.content.Context;
import android.widget.Spinner;

// A Select's Spinner: reports every pick, the current item's too, which onItemSelected leaves out.
// nv's own sets come back too; the core's silent flag drops them (controls_android.odin).
public final class NvSpinner extends Spinner {
    private final long handle;

    public NvSpinner(Context ctx, long handle) {
        super(ctx, MODE_DROPDOWN);
        this.handle = handle;
    }

    @Override
    public void setSelection(int position) {
        super.setSelection(position);
        nativeOnPick(handle, position);
    }

    private static native void nativeOnPick(long handle, int index);
}
