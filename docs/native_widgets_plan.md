# Native components instead of canvas: plan

This plan follows the investigation in `docs/native_vs_canvas.md` (2026-12-10), in its suggested
order.

**Rules for every step:**
- Each step is its own branch and lands with its tests. Write a failing test first where the core
  changes.
- `odin run tools/nvbuild -- ci` passes before a step is done.
- The consumer app (`~/projects/consumer_app`) still passes `odin run tools/appbuild --
  check` and `-- test`. A public API change is mirrored there on a branch of its own.
- Backend work that tests can't reach gets a click-through on each platform it touches. The step
  names that click-through, and the report says which platforms it was not done on.
- Each step updates its topic notes: `docs/notes/api.md`, `widgets.md`, and the widget list in
  `CLAUDE.md` when a widget is added.

**Open decision before step 5.** The consumer app keeps Flutter's Material 2 dark look and layout
numbers, and native controls look like their platform. Steps 1 to 4 improve nv whatever the
answer. Step 5 moves the app only as far as the decision allows.

## 1. nv internals, no API change (branch `native-internals`)

**Status (2026-12-10).**
- **1a done:** verified on the `Pixel_10` emulator.
- **1b done:** verified on macOS, both on screen and through `automation_png`.
- **1c done:** GtkPicture works, including in boxes smaller than the bitmap. Verified in the
  Linux VM (GTK 4.22) against main's drawing area, with a later swap and clear. GTK 3 keeps the
  drawing area. nv already needs GTK 4.10, so there is no version branch. Not run on the Pi.
- **1d done:** `BS_PUSHBUTTON`s painted on `NM_CUSTOMDRAW` (not `BS_OWNERDRAW`, which adds no
  hover). Verified on Windows 11: mouse, Left / Right, Space and Enter; MSAA reads role push
  button and the names. Not run: Narrator itself, the light theme, an open drawer.
- **1f done:** Tab order through `IsDialogMessageW` (`docs/notes/platforms.md`, Win32). Verified on
  Windows 11: root and Scaffold Tab orders, Shift+Tab, Enter in the input and on buttons, the
  modal dialog's trap, a canvas with `on_key` passing Tab on, the bar's trailing view disabled
  under a modal dialog, `&` in a title not acting as a mnemonic, and a FAB click leaving the
  focus in an input.
- **1e done, custom draw kept.** The tile view (`LV_VIEW_TILE`, two columns, a per-line
  custom-draw stage) matched the row height, dark colours, hover and selection, within 2 px. It
  can't honour `List.title_style` / `subtitle_style`: it sizes its lines from the control's font,
  so a 22 pt title drew at the default size and the subtitle line vanished.

**Status of steps 2 to 5 (overnight run, 2026-12-10).** Local commits only, nothing pushed:
- **2 done** on `widget-styles` (`5eb0fa7` core, `0a18ca0` backends): `Label.align` / `wrap`
  (`_label_measure_wrapped`, `node_height_for`), `Button.kind` / `color` / `icon`,
  `button_set_enabled`, `Dialog_Button.kind` / `color`. The Controls page was clicked through on
  the Android emulator, Windows 11 and the web (headless Chrome). macOS was checked only offscreen
  (the screen was locked), iOS on the simulator without taps, and GTK 4 / 3 in the VM without
  clicks. All of them in light and dark.
- **3 done** on `new-widgets` (`a472bd6` core, `85179fd` backends, `32f2224` review fixes): Toggle,
  Select, Slider, Segmented and `menu_show` in `nv/controls.odin`, `Input.lines`, and
  `Progress.linear`.
  - Stock controls page clicked through on Android, Windows, GTK 4 / 3 and the web. iOS was driven
    by native events (no simctl taps). macOS was checked offscreen, plus a pop with the menu open.
  - *Deviations from the plan.* All seven are on one branch, not one each. Linear progress is
    drawn on the progress canvas (one look, no backend), not native. macOS multi-line is a wrapping
    NSTextField, not an NSTextView, so it doesn't scroll past its lines. The automation types are
    `.Control` elements (Switch, Checkbox, DropdownButton, Slider, SegmentedButton), not new
    `Auto_Kind` values. The tester has `tester_slide` / `tester_select` / `tester_menu_*` rather
    than `tester_drag` on a slider.
  - *Gaps.* No menu icons on iOS (action sheet), Android (PopupMenu) or Windows (no owner draw);
    no red text in the Windows menu. iOS: a programmatic `menu_show` while another sheet is
    dismissing may never present (review, unverified). The page doesn't scroll up for the keyboard
    on iOS.
- **4a done, 4b: don't build now.** The spike's code is on `list-cells` (`093ca2d`); findings,
  numbers and the 4c test list are in `docs/list_cells_spike.md`.
  - GTK 4 work per frame: Canvas_List 0.54 ms, native cells 13.5 ms (2.6 ms with 64 kept rows).
  - Row heights missed the consumer app's wrapped rows for lack of a line height in `Text_Style`; that
    has landed since (`c07cf7b`, `d1523cb`), unmeasured in cells.
  - Sticky headers only on macOS and GTK ≥ 4.12. Win32 needs a core scroller. The spike has no
    GTK 3 cells, which the AM62 runs.
  - Its three follow-ups have landed on `main`: shared GTK Container CSS rules (`c8fa374`, a row
    build went from 2.2 ms to 0.27 ms), `Label.wrap` everywhere (`0a18ca0`), the line height.
- **5 in progress** in the consumer app.
  - `native-widgets-step2` (`586535c`, `08b2480`, `2414285`): dialog chrome, the text and icon
    canvases, and the login buttons.
  - `native-widgets-step3` (`460454a` … `585e89b`): toggles, Selects, the ⋮ and dropdown menus, the
    transfer strip and export progress, and the CA certificate input.
  - Canvases went 57 → 27. `appbuild check` / `test` pass, along with `cycle:simulator:3`; the
    app has to build with `NV_ROOT` at `new-widgets` for step 3.
  - Left for step 4: the checkboxes, switches and selects inside canvas lists.
  - nv gaps it hit:
    - `Dialog_Button`s are always equal width (Material ends them)
    - nothing measures text or a view outside a draw
    - no minimum button / container size
    - no letter spacing or line height in `Text_Style`
    - no plain icon widget, and the icon always sits before the title
    - missing icons (copy, upload, swap, lock reset, save)
    - no checked `Menu_Item`
    - no colour on Toggle / Select

**Found along the way:**
- **No Tab order on Windows.** nv ran no dialog manager (`IsDialogMessage`), so Tab moved the
  focus nowhere on Windows, for any control. Fixed by **1f**.
- **Windows list rows have no accessible name.** The report view's rows return empty text (custom
  draw paints it), so MSAA names every row "" and Narrator reads nothing. The tile view gave
  them the title as the name and the subtitle as the description. Needs its own fix, e.g. the
  real title from `LVN_GETDISPINFOW` outside the row's own paint.
- **Android row taps after a pop.** Once any page is popped back to the root, the example's
  lists no longer take row taps on Android. This was reproduced on `main` too, so it predates
  this branch. It needs its own investigation.

**1a. Android FAB and tab icons.**
- *Problem.* `fab_init` and the tab items use only `android_icon_res`
  (`nv/scaffold_android.odin:72`, `:127`), the framework's Holo drawables. An icon without one (Hub,
  Shield, Verified, …) falls back to Add on a FAB and shows nothing on a tab. The bar already draws
  Material paths (`android_icon_drawable`).
- *Change.* The FAB and the tabs take `android_icon_drawable` first and fall back to
  `android_icon_res`, as the bar does.
- *Tests.* `test_svg_material_icons` skips icons without a path. Add a check that every `Icon` but
  `.None` has one, so the drawable is never nil.
- *Click-through* on the emulator: a Hub FAB, a Hub tab, recolouring on a theme flip, and rotation.

**1b. macOS Image without `drawRect:`.**
- *Change.* `NVImageView` becomes a layer-backed NSView:
  - `layer.contents` holds the CGImage.
  - `contentsGravity` follows the fit: resizeAspect, resizeAspectFill or resize.
  - `masksToBounds` clips a Cover.
  - `contentsScale` follows the window's backing scale.
- *Tests.* The core is unchanged. `image_fit_rect`'s tests stay for the backends that still draw.
- *Click-through:* Contain, Cover and Fill on the example's images, a window moved between Retina
  and non-Retina screens, a URL image arriving late, and `image_set_bitmap` replacing an image.

**1c. GTK 4 Image through GtkPicture.**
- *Spike.* Try `GtkPicture` with `content-fit` (GTK 4.8+) and `can-shrink`, sized by the core
  through `view_place`.
- *If it works:* use it when `gtk_get_minor_version() >= 8`. Keep the GtkDrawingArea below that
  and on GTK 3.
- *If it doesn't:* keep the DrawingArea and write the reason in `widgets.md`, replacing the
  current note "can't be made smaller than its paintable".
- *Tests.* The core is unchanged.
- *Click-through:* desktop GTK 4, and the Raspberry Pi's GTK 4.18 (the board that needed the
  bundled icons).

**1d. Windows tab bar and FAB: focus and accessibility.**
- *Problem.* `NVTabbar` and `NVFab` (`nv/scaffold_windows.odin`) are custom windows. They have no
  `WS_TABSTOP`, no keyboard, and no accessible name or role. They are mouse only.
- *Change.*
  - Each tab cell becomes a `BS_OWNERDRAW` push button that keeps today's GDI+ paint. Left and
    Right move between cells; Space and Enter select.
  - The FAB becomes a `BS_OWNERDRAW` button with its `SetWindowRgn`.
  - The window text is the title, or the icon's name, which gives MSAA and UIA a name and a
    button role.
  - Focus draws a focus ring in the accent colour.
- *Tests.* `tabbar_notify` and `fab_notify` keep their core tests. Nothing new is reachable from
  the mock.
- *Click-through:* Tab reaches the tabs and the FAB; the keys work; Narrator reads the names; the
  dark and light themes; an open drawer and a modal dialog still block them.

**1e. Windows two-line list rows (optional).**
- *Try* the ListView tile view (`LV_VIEW_TILE`, `LVTILEINFO`, two columns) in place of the
  `NM_CUSTOMDRAW` text.
- *Keep the custom draw* if the row height, dark colours or selection don't match the other
  backends.
- *Click-through:* the example's list in both themes, with keyboard and mouse selection.

**1f. Windows Tab order.**
- *Problem.* Tab and Shift+Tab move the focus nowhere. Enter doesn't press a dialog's default
  button.
- *Change.* The message loop runs `IsDialogMessageW` for the top window, which needs
  `WS_EX_CONTROLPARENT` on the holders. Canvases that take keys (`Canvas.on_key`, which maps
  `VK_TAB`) answer `WM_GETDLGCODE` with `DLGC_WANTALLKEYS` while they have keys. A modal dialog
  keeps the focus inside its card.
- *Tests.* None in the core: the mock has no focus order.
- *Click-through:* Tab walks the inputs, buttons, list, FAB and tabs in order; Shift+Tab walks
  back; a canvas with `on_key` keeps Tab; a modal dialog traps it.

## 2. Extend the existing widgets (branch `widget-styles`)

These are additive API changes: the zero value keeps today's behaviour, so no app breaks.

**2a. Label wrapping and alignment.**
- *API.* `Label.align: Text_Align {Start, Center, End}` and `Label.wrap: bool`. With `wrap`, the
  label breaks lines at its width.
- *Core.* Wrapping needs height for a given width. `view_measure(v) -> [2]f64` becomes
  `view_measure(v, max_width: f64)`, where 0 means unbounded. `node.odin` measures a wrapping leaf
  once its width is known, so a Column gives a wrapping label its width before asking its height.
- *Backends.*

  | Platform | Wrapping | Alignment |
  |---|---|---|
  | macOS | `NSTextField` `preferredMaxLayoutWidth` + `cellSizeForBounds:` | `alignment` |
  | iOS | `numberOfLines = 0` + `sizeThatFits:` | `textAlignment` |
  | Android | `TextView` measured with `AT_MOST` | `setGravity` |
  | GTK | `gtk_label_set_wrap` + `gx_measure` for a width | `xalign` |
  | Windows | `DrawTextW(DT_CALCRECT \| DT_WORDBREAK)` with `SS_LEFT` / `SS_CENTER` / `SS_RIGHT` | (same styles) |
  | Web | `white-space: pre-wrap` | `text-align` |

- *Tests.*
  - `layout_test.odin`: the mock's measure gets the width. A wrapping label in a 100-wide Column
    is as high as the mock's lines for 100. A non-wrapping label is measured once, unbounded.
  - A wrapping label in a Row's flex child.
  - Remeasuring after `label_set_text`.
  - The tester's headless backend wraps by its fixed glyph width, so a tester test checks a
    label's frame.
- *Click-through* per backend: a long message in a dialog, centred and end-aligned labels, and a
  resize that rewraps.

**2b. Button style, icon and disabled state.**
- *API.*
  - `Button.kind: Button_Kind {Default, Filled, Text, Outlined}`. Filled uses the accent, Text has
    no frame.
  - `Button.color`: the fill or the text colour by kind. Alpha 0 means the theme's.
  - `Button.icon: Icon` before the title.
  - `button_set_enabled(h, bool)`. New parts are `Button_Part.Style` and `.Enabled`.
- *Backends.* Text and Outlined are the platforms' own plain / borderless styles where they exist:
  - macOS: NSButton `bezelStyle` and `bordered`, `contentTintColor`.
  - iOS: `UIButton.Configuration` `filled` / `plain` / `bordered`.
  - Android: a GradientDrawable background, as the FAB uses.
  - GTK: the `suggested-action` and `flat` CSS classes, colour per widget through CSS.
  - Windows: `BS_OWNERDRAW` for Filled, Text and a custom colour (GDI+, as `nav_draw_button`).
    This finally honours `style.color`.
  - Web: CSS classes.
- *Icons* come from the bar's sources: SF Symbols, `android_icon_drawable`, the bundled GTK icons,
  Segoe MDL2, and nv.js's SVG.
- *Tests.*
  - Mock: `button_update` gets `{.Enabled}`.
  - A disabled button's `button_notify` doesn't call `on_click`, and neither does `tester_tap`.
  - A detached scope's button stays silent.
  - The tester reports the enabled state. `Auto_Element` gets `enabled: bool`, which the tester's
    `find_hit` respects.
- *Click-through* per backend: the four kinds in both themes, with an icon, disabled, and in a
  light dialog card.

**2c. Dialog buttons.**
- *API.* `Dialog_Button.kind` and `.color`, the same fields as 2b, passed through to
  `button_create` in `dialog_present`. Material's text buttons (`kind = .Text`) and a destructive
  red become possible.
- *Tests.* `dialog_present` gives the buttons their kind and colour (mock log), and
  `test_dialog_padding` still holds.

## 3. New widgets (one branch each: `toggle`, `select`, `popup-menu`, `linear-progress`, `multiline-input`, `slider`, `segmented`)

Every widget follows the usual shape:
- An `X` struct, `x_create(X) -> X_Handle`, `view(h)` and `x_set_*`.
- Callbacks take `user` first.
- A `scope` with a `scope_live` check in its notify.
- `x_init` / `x_update(h, X_Parts)` in `Backend`, with the mock and the tester's headless backend
  implementing both.
- `auto_register` with a new `Auto_Kind` where the existing ones don't fit.
- A programmatic set never fires the change callback (`silent`, as `input_set_text`).

Every widget gets the same **tests**:
- **Mock:** create, update and notify through the mock log; a set is silent; a dead handle does
  nothing; a popped page's widget delivers nothing; `mock_end` shows no leaks.
- **Tester:** the headless backend acts like the control. `tester_tap` toggles, selects or
  presses; `tester_element` reports `value` and `text`. A `tester_test.odin` case drives it from a
  page.
- **Example app:** a demo page in `app/` (a "Controls" bar action), which is also the
  click-through script.
- **Click-through:** all six platforms, both themes.

Ordered by what the app needs most:

**3a. Toggle: switch and checkbox.**
- *API.* `Toggle{kind: {Switch, Checkbox}, on, label, on_change(user, on), user}`, with
  `toggle_set_on` and `toggle_set_enabled`.
- *Natives:*

  | Platform | Switch | Checkbox |
  |---|---|---|
  | macOS | NSSwitch | NSButton (switch type) |
  | iOS | UISwitch | UISwitch (no native checkbox) |
  | Android | Switch | CheckBox |
  | GTK | GtkSwitch + label | GtkCheckButton |
  | Windows | `BS_AUTOCHECKBOX` (no native switch) | `BS_AUTOCHECKBOX` |
  | Web | `<input type=checkbox role=switch>` | `<input type=checkbox>` |

- *Automation.* `Auto_Value` already exists for this.

**3b. Select (dropdown).**
- *API.* `Select{options: []string, selected, on_change(user, index)}` with `select_set_options`
  and `select_set_selected`.
- *Natives:* NSPopUpButton, a UIButton with a UIMenu (`showsMenuAsPrimaryAction`), Spinner,
  GtkDropDown (GTK 4) / GtkComboBoxText (GTK 3), a `CBS_DROPDOWNLIST` ComboBox, `<select>`.
- *Tester.* `tester_select(w, f, index)`.

**3c. Popup menu.**
- *API.* An action, not a widget:
  `menu_show(Menu{items: []Menu_Item{title, icon, destructive, enabled}, on_select(user, index), user}, anchor)`.
  The anchor is a widget handle or a canvas rectangle, since the app's ⋮ buttons are canvas
  areas.
- *Natives:*
  - macOS: `NSMenu popUpMenuPositioningItem:`.
  - GTK: `GtkPopoverMenu` / `GtkMenu` pointing at the rectangle.
  - Windows: `TrackPopupMenuEx`.
  - Android: `PopupMenu` on a transient anchor view placed at the rectangle in the page's holder.
  - iOS can't open a UIMenu from code, so it uses a `UIAlertController` action sheet (a popover at
    the rectangle on iPad).
  - Web: nv.js builds a DOM menu. The web has no native one.
- *Rules.* At most one at a time. It closes when its page is popped, with no callback. It belongs
  to the top page, like `File_Request`.
- *Tests.* The mock covers show, select, a dismissal that calls nothing, and a pop that closes it.

**3d. Linear progress.**
- *API.* `Progress.linear: bool`. The circular one stays drawn.
- *Natives:* an NSProgressIndicator bar, UIProgressView, a horizontal ProgressBar, GtkProgressBar
  (`pulse` for indeterminate), `PROGRESS_CLASS` (`PBS_MARQUEE` for indeterminate), `<progress>`.
- *Gaps.* UIProgressView has no indeterminate mode, so iOS keeps the drawn one for nil. Win32
  ignores the bar colour under visual styles, so it keeps the system colour.
- *Tests.* A linear progress is a backend view, not a canvas: the mock log shows the init and the
  value updates.

**3e. Multi-line input.**
- *API.* `Input.lines: int`. 0 and 1 are today's field. More gives a scrolling multi-line field
  whose natural height is `lines` lines. Return inserts a newline and there is no `on_submit`.
- *Natives:* NSTextView in NSScrollView, UITextView, EditText with
  `TYPE_TEXT_FLAG_MULTI_LINE`, GtkTextView in GtkScrolledWindow, Edit with `ES_MULTILINE |
  ES_AUTOVSCROLL | ES_WANTRETURN`, `<textarea>`.
- *Tests.* `tester_enter_text` with `"\n"`, and `on_change` per edit.

**3f. Slider.**
- *API.* `Slider{min, max, value, step, on_change, on_end}`.
- *Natives:* NSSlider, UISlider, SeekBar (scaled to an integer range), GtkScale, `TRACKBAR_CLASS`,
  `<input type=range>`.
- *Tests.* `tester_drag` on a slider moves its value, and `on_end` runs once.

**3g. Segmented control.**
- *Natives:* NSSegmentedControl and UISegmentedControl. The rest build it from stock pieces:
  - Android: a LinearLayout of toggle buttons, as its tab bar.
  - GTK: linked GtkToggleButtons.
  - Windows: `BS_PUSHLIKE` radio buttons.
  - Web: a button group.
- *Priority.* Lowest. Do it only if the app's Topology / Overview toggle moves.

## 4. Native list with custom cells (branch `list-cells`, spike first)

**4a. Spike (throwaway branch).**
- *API sketch.* `List.cell: proc(user, row, page) -> View`, which builds a row from nv widgets, and
  `List.sections`.
- *Questions it must answer:*
  - **Cell lifetime against the scope model.** Does each cell get a child scope? Is that scope
    retired when the native list recycles the cell (UITableView dequeue, ListView `convertView`,
    GtkListView's factory unbind, the Win32 virtual list), or rebuilt on bind?
  - **Variable row heights.** The core measures the cell's view per row.
  - **Section headers.**
  - **Pull to refresh.** UIRefreshControl exists. SwipeRefreshLayout is AndroidX only, so the
    other platforms would need a drawn indicator over the list.
  - **Reorder drag.**
  - **Automation keys inside cells**, and `find_*` in the tester.
  - **Win32**, which has no list that hosts child windows. It may need its own scrolling holder.
- *Measurement.* Port the consumer app's `settings_page` to it. Compare against the GPU Canvas_List:
  GTK frame time while scrolling, memory, how faithfully the M2 row heights come out, and how many
  of its widget tests survive unchanged.

**4b. Decision.** Write the numbers into this plan. Build it only if the spike meets the app's
scroll performance on GTK (the AM62's PowerVR too) and its tests carry over.

**4c. Implementation.** Its own test list, written after 4a.

## 5. The consumer app (branches in that repo, after the decision above)

**After step 2:**
- Dialog chrome to native widgets: the `ed_*` helpers in `editor_dialog.odin`, `setup_dialogs`,
  `live_dialogs`, `editor_callable`, `grid_dialogs`, `config_dialogs`, the `offline_maps_page`
  alerts, and the `user_management_page` recovery dialog. This removes about 20 of the 57
  canvases.
- The trivial text and icon canvases: `config_page` ×2, the `login_view` name, the `live_dialogs`
  counter, the lock views, the `connect_page` picture.
- `login_view`'s buttons.

**After step 3:**
- `editor_callable` toggles, `group_page` select-all and the dialog checkboxes.
- The `form_dialog` and `settings_page` pick lists to a Select.
- The ⋮ menus to `menu_show`.
- `transfer_strip` to labels, linear progress and buttons.
- `audit_forwarding_page`'s certificate to a multi-line Input.

**After step 4:** the pane pages, one page per commit, starting with `settings_page`.

**Tests for each move:**
- The page's widget tests in `src/widget_tests/` pass unchanged or are updated in the same commit.
  `find_text` already finds native labels and buttons.
- `appbuild check` and `appbuild test` pass.
- A `cycle:simulator:3` smoke run.
- A screenshot comparison with the Flutter app for the moved page.
