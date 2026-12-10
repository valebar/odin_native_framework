# Native components instead of canvas: investigation

TODO item (8.12.2026): "Investigate what can be drawn with the native components instead of using canvas".
Investigated 2026-12-10 over nv (this repo) and its main consumer, the consumer app. Nothing was changed.

## Summary

- **nv itself draws little.** Most self-painted pieces are Windows chrome, where Win32 has no stock
  control. A few are worth replacing (below). Progress should stay drawn.
- **The consumer draws almost everything.** The consumer app has 57 `canvas_create` sites and 2
  `canvas_list_create` sites. The two lists host 22 pages plus the SETUP tab. Against that it uses
  3 files with `label_create`, 5 `button_create`, 16 `input_create` and 0 `list_create`. Much of it
  is data visualisation and has to stay drawn. A large share, though, is plain chrome: dialog
  titles, button rows, switches, checkboxes, dropdowns, chips and progress bars. It is drawn
  because nv has no such control, or because nv's control lacks a style.
- **The structural blocker is lists.** Most switches, checkboxes and spinners sit inside rows of a
  `Canvas_List`, and a native view cannot live inside a canvas row. Those pages go native only
  together with a native list that holds custom cell views. That is the largest single item.
- **The design tension.** The app is a Flutter port that keeps the Material 2 dark look and layout
  numbers. Native controls look different on every platform. Each step below trades fidelity for
  native behaviour: accessibility, keyboard, IME, system animations, and less draw code.

## 1. What nv paints itself

| Element | Backend | Where | Stock replacement | Verdict |
|---|---|---|---|---|
| Progress (circular) | all | `nv/nv.odin:2747` `progress_create` / `progress_draw` | NSProgressIndicator (determinate too); UIActivityIndicatorView, GtkSpinner and Android ProgressBar are indeterminate only; **nothing circular on Win32 or the web** | Keep drawn: no platform covers it fully |
| Image | macOS | `nv/image_macos.odin` `NVImageView drawRect:` ("NSImageView has no aspect-fill") | layer-backed NSView, `layer.contents` + `contentsGravity` (resizeAspect / resizeAspectFill / resize) | **Replace**: GPU-composited, no `drawRect:` |
| Image | GTK 4 | `nv/image_gtk4_linux.odin` (GtkDrawingArea + cairo; "GtkPicture can't be made smaller than its paintable") | GtkPicture `content-fit` + `can-shrink` (GTK ≥ 4.8) | **Re-test**; keep the DrawingArea for GTK 3 |
| Image | Windows | `nv/image_windows.odin` (GDI+) | Static `SS_BITMAP` stretches only, no contain / cover | Keep |
| Container, dialog card, scrim | Windows | `nv/container_windows.odin`, `nv/dialog_windows.odin` | none in Win32 | Keep |
| Bar back / menu / actions | Windows | `nv/nav_windows.odin:129` (owner-drawn buttons, Material SVG paths) | `ToolbarWindow32`, or buttons with Segoe Fluent glyphs as the FAB already uses | Optional: they are already stock buttons |
| Bottom tab bar `NVTabbar` | Windows | `nv/scaffold_windows.odin:228` | `ToolbarWindow32` with `TBSTYLE_CHECKGROUP` | **Replace or fix**: no focus, no `WS_TABSTOP`, no accessibility today |
| FAB `NVFab` | Windows | `nv/scaffold_windows.odin:97` | none; a `BS_OWNERDRAW` button keeps the look | **Fix**: same focus and accessibility gap |
| Two-line list rows | Windows | `nv/list_windows.odin:84` (`NM_CUSTOMDRAW`) | ListView tile view (`LV_VIEW_TILE`, `LVTILEINFO`) | Try it |
| Input hint | Windows | `nv/input_windows.odin:123` | `EM_SETCUEBANNER` (unreadable on a dark field) | Keep |
| Icons | Android | `nv/icon_android.odin` (Material paths → ShapeDrawable) | VectorDrawable XML (needs the app's resources) | Keep. See the inconsistency below |
| Hub icon | Apple | `nv/icon_apple.odin` | a custom SF Symbol (needs an asset catalog) | Keep |
| Bundled icons | GTK | `nv/gtk4_linux.odin:148`, `nv/gtk3_linux.odin:284` | GtkImage from symbolic SVGs (fails to recolour on Raspberry Pi OS GTK 4.18) | Keep |
| NvHolder rounded clip | GTK 3 | `nv/gtk3_linux.odin:522` | none (GTK 3 has no `overflow`) | Keep |
| Scroll thumb, RefreshIndicator | all | `nv/canvas_list.odin:290`, `:373` | part of the single-canvas design | Keep |
| Touch tooltip bubble | iOS, Android, web | `nv/tooltip_*.odin` | per view only, not per canvas rectangle; built from stock views already | Keep |

**Inconsistency found on Android.** The bar's action icons use the Material paths
(`android_icon_drawable`, `nv/nav_android.odin:259`). The FAB and the scaffold tabs use only the
framework's Holo resources (`android_icon_res`, `nv/scaffold_android.odin:72`, `:127`). So:

- An icon with no Holo resource falls back to Add on a FAB.
- The same icon shows nothing on a tab.

Switching both to `android_icon_drawable` would fix it. I have not checked this on a device.

## 2. Stock controls nv does not wrap

| Control | macOS | iOS | Android | GTK | Win32 | Web |
|---|---|---|---|---|---|---|
| Switch | NSSwitch | UISwitch | Switch | GtkSwitch | none (checkbox) | checkbox `role=switch` |
| Checkbox | NSButton switch type | none (UISwitch) | CheckBox | GtkCheckButton | BS_AUTOCHECKBOX | `type=checkbox` |
| Radio | NSButton radio | none | RadioButton | GtkCheckButton group / GtkRadioButton | BS_AUTORADIOBUTTON | `type=radio` |
| Slider | NSSlider | UISlider | SeekBar | GtkScale | TRACKBAR_CLASS | `type=range` |
| Dropdown | NSPopUpButton | UIButton + UIMenu | Spinner | GtkDropDown / GtkComboBoxText | ComboBox | `<select>` |
| Popup menu | NSMenu | UIMenu | PopupMenu | GtkPopoverMenu / GtkMenu | TrackPopupMenuEx | none (DOM) |
| Segmented | NSSegmentedControl | UISegmentedControl | none in framework | linked GtkToggleButtons | none | none |
| Linear progress | NSProgressIndicator bar | UIProgressView (determinate only) | ProgressBar horizontal | GtkProgressBar | PROGRESS_CLASS | `<progress>` |
| Multi-line text | NSTextView | UITextView | EditText multiline | GtkTextView | Edit ES_MULTILINE | `<textarea>` |
| Date picker | NSDatePicker | UIDatePicker | DatePickerDialog | GtkCalendar (no time) | DATETIMEPICK_CLASS | `type=date` |
| Search field | NSSearchField | UISearchBar | SearchView | GtkSearchEntry | none (Edit) | `type=search` |

The best coverage across all six platforms is: switch / checkbox (Win32 falls back to a checkbox,
iOS to a UISwitch), slider, dropdown, popup menu, linear progress and multi-line text. Segmented
control and date picker each have gaps on two platforms. nv's existing widgets also lack features
the app needs:

- **Label:** no wrapping, no alignment.
- **Button:** no icon, no filled / text / outlined style, no disabled state. Windows ignores the
  text colour.
- **List:** title and subtitle only, fixed row height, no custom cell content.
- **Scaffold:** a FAB cannot be shown or hidden at runtime, and tabs cannot be hidden or show
  pictures.

## 3. What the consumer app draws (summary of the survey)

**Must stay canvas.**
- LIVE's data widgets: meter, recorder, FFT, vector scope, LED, bar, map, video.
- The output-signal chart.
- The Overview grid: pinned columns, drag-resize, sparklines.
- The container editor table, the offline-download map, the HSV colour picker and the QR code.
- The ads overlay, the walkthrough cut-outs and the monitor row (borderline).

**Could use nv widgets that exist today.**
- Dialog titles, messages and button rows. About 20 of the 57 canvases are dialog parts: the
  `ed_*` helpers in `editor_dialog.odin`, `setup_dialogs`, `live_dialogs`, `editor_callable`,
  `grid_dialogs`, `config_dialogs`.
- Trivial text and icon canvases: `config_page` ×2, the `login_view` app name, the `live_dialogs`
  counter, the lock views, the `connect_page` picture.
- The login view's buttons.
- The drawer menu.
- The LIVE FAB.

The blockers are the missing Label and Button features listed in section 2.

**Need a control nv lacks.**

| Control | Where the app draws it today |
|---|---|
| Switch | `draw_switch`, 7 files |
| Checkbox | `draw_checkbox_at`, about 9 files |
| Radio | `editor_dialog` |
| Dropdown | about 6 files; each opens a pick-list dialog (`form_dialog.odin:5`: "nv has no dropdown") |
| Popup menu | 5 places |
| Segmented | 5 places (e.g. `config_header`'s Topology / Overview) |
| Chips | |
| Linear progress | `transfer_strip`, `setup_draw` |
| Range slider | |
| Date-range picker | `audit_log_page.odin:9` |
| Multi-line field | `audit_forwarding_page.odin:10` |
| Other | expansion tiles, bottom sheet, reorderable list, tree view, its own nav bar / rail |

**Most-used drawn helpers.**

| Helper | Calls | Files |
|---|---|---|
| `draw_icon` (MaterialIcons font glyphs) | 195 | 48 |
| `draw_text_mid` | 148 | 40 |
| `draw_progress` | 20 | 13 |
| `draw_button` | 11 | 8 |
| `draw_checkbox_at` | 9 | 7 |
| `draw_switch` | 7 | 7 |

All of these live in `material_draw.odin` and `icons.odin`.

**Blockers that apply everywhere.**
- The required M2 look, read from `g_theme`, with custom fonts (MyriadProCondensed, PT Mono,
  MaterialIcons).
- 83 `auto_region` calls carry keys and tooltips for automation.
- 99 widget-test files find drawn text via `find_text` / `find_key`. Native views are found too,
  but the tests would need checking.
- The GPU canvas exists because GTK re-rasterizes a cairo canvas on every window draw.

## Recommendation

Do it in steps that each stand alone and each land with tests.

1. **nv internals (low risk, no API change):**
   - macOS Image via `contentsGravity`.
   - Re-test GtkPicture on GTK 4.
   - Windows tab bar and FAB: focus and accessibility (toolbar or owner-drawn buttons).
   - Android FAB and tab icons through `android_icon_drawable`.
2. **Extend existing widgets:**
   - Label: wrapping and alignment.
   - Button: style (filled / text / outlined), icon, disabled, colour on Windows.
   - Dialog_Button: style and colour.

   This alone lets the app move its dialog chrome (about 20 canvases), the login view and the
   trivial canvases to native views.
3. **New widgets with good six-platform coverage:** Switch and Checkbox (one widget with a style),
   Dropdown / popup menu, linear progress, multi-line Input. Then Slider and Segmented. Each needs
   a `Backend` field, the mock, the headless tester, and a click-through per backend.
4. **A native list with custom cells and section headers.** This is the prerequisite for the 22
   pane pages, the settings switches and the list checkboxes. Prototype it on one page
   (`settings_page`) and measure:
   - GTK performance against the GPU canvas.
   - Row-height fidelity.
   - What it costs the tests and `auto_region`.

   Decide only after that.

Keep drawn:
- Progress (circular).
- The Windows Container, dialog and scrim.
- GTK 3's image and clip.
- Everything in "must stay canvas" above.

The open decision is yours. How much platform look is acceptable in the consumer app in exchange
for native controls? If the M2 look must stay exact, steps 3 and 4 buy little there. Step 1 still
improves nv itself.
