# Native widgets, part 3: the canvases left in the consumer app

Follows `docs/native_gaps_plan.md` (steps 0 to 8, done 2026-12-12). Inventory of the consumer app
`master` at `2f95c90`: every `canvas_create` / `canvas_list_create` in `src/` (25), sorted into
what stays drawn, what can move with today's nv, and what waits for an nv gap. `widgets/testkit`
and `video_smoke.odin` are test and smoke tools and are left out.

## Stays drawn (14)

| Site | What | Why |
|---|---|---|
| `live_page.odin:207` | LIVE: views, recorders, page dots, FAB | Charts at ~30 fps, gestures |
| `offline_download_page.odin:97` | Offline map download | Map tiles |
| `editor_color.odin:205` | Colour picker | HSV planes |
| `component_grid.odin:156` | CONFIG Overview table | Pinned columns, sparklines, resizing |
| `pane_host.odin:129` | Component pages (Canvas_List) | Step 4b: no native cells |
| `setup_page.odin:84` | SETUP list (Canvas_List) | Step 4b |
| `editor_table.odin:377` | List / dict / struct editors | A table with one floating Input |
| `grid_dialogs.odin:199` | SELECT COLUMNS | Drag reorder with edge scroll |
| `config_walk.odin:37`, `setup_page.odin:136` | Walkthrough overlays | Scrim with highlight cut-outs, fades |
| `shell.odin:154` | Ads overlay | Animated, slides over the bodies |
| `monitor_row_draw.odin:53` | MonitorRow pills | A Wrap; nv has none (low value) |
| `live_page.odin:1657` | LIVE bar barrier | Draws nothing: a tap catcher |
| `editor_callable.odin:263` | Callable results | Unbounded rows (3000 in a test): `Scroll` builds them all, the canvas draws the shown ones |

## Can move with today's nv (3)

The function block options dialog moved first (the consumer app `native-part3`, `60a7331`).

- **`component_page.odin:937`, function block options dialog.** Title, divider, CONFIGURE
  (Filled) and REMOVE (Outlined), 200 × 40: a Label, a 1 px Container, two Buttons in sized
  Containers. `button_set_enabled` for the locks.
- **`pane_host.odin:189`, the pane's app bar.** Back Icon button, centred title Label, actions as
  Icon or Text buttons, then the markers. A Row inside a Container. The markers stay drawn until
  the marker pills move (below).
- **`live_recorder_input.odin:279`, the "Signals" legend dialog.** A Column of Rows (an 18 × 5
  Container, a Label). Clipped at 20 % of the screen today; with more signals than fit it needs
  the scroll view.

## Waits for an nv gap (3)

The drawer, the marker pills, the DISCONNECTED list and the nav bar are native on the consumer app
`master` (step 3 below).

| Site | What | Needs |
|---|---|---|
| `device_list.odin:91` | CONNECT / group device list | Pull-to-refresh on a `Scroll`, replacing its child, the walkthrough copy (`device_list_draw_row`) |
| `config_list.odin:133` | CONFIG topology cards | Measured 2026-12-13 (step 5): builds 20–50× slower than its canvas |
| `config_header.odin:63` | Topology / Overview pill | `Segmented`, if the M2 look may go |

`Ed_List` alone is six dialogs (`editor_scalar` ×3, `editor_callable`, `live_dialogs` ×2,
`grid_dialogs`), all drawn through one canvas proc.

## The nv gaps, by what they unlock

1. **Scroll view.** A scrolling Column: NSScrollView, UIScrollView, ScrollView, GtkScrolledWindow,
   `overflow: auto` on the web; Win32 has no scrolling holder, so a core scroller (the one the
   list-cells spike asked for). The core lays the child out at its natural height and the backend
   places it at the offset. Tester: `tester_scroll_until` into it. Unlocks the results dialog,
   the device list, the CONFIG list and the long `Ed_List`s.
2. **Tap row.** A Container that takes a tap with a pressed ink (Material's InkWell / ListTile),
   with an automation key. Unlocks the drawer, the marker pills, the device rows, `Ed_List`
   rows.
3. **Radio.** `Toggle_Kind.Radio`: NSButton radio, Android RadioButton, GtkCheckButton in a
   group, `BS_AUTORADIOBUTTON`, `<input type=radio>`; iOS has none (a checkmark, as Settings
   does). The app keeps the group (one `on` at a time). Unlocks the `Ed_List` radios.
4. **Plain icon, icon over title.** An `Icon` view, and `Button` with the icon above its title.
   Unlocks the disconnected list and the nav bar items.

## Measurements (2026-12-12): what a canvas costs

Speed and memory decide the order. A canvas that stays a canvas is fine where it costs nothing.

- **Linux, a GL canvas (`gpu`):** about 2 MB of malloc while shown (its own GL context, nanovg
  context and font uploads). GTK 3 in the VM, `cycle:simulator:3:live:8`, the nav bar as GL vs
  cairo, two runs each: 143.90 / 143.86 MB against 141.85 / 141.87 MB after cycle 1; consumer's pool
  29.47 against 29.16 MB. Before the connect (no nav bar shown) equal. RSS too noisy to tell. A
  cairo canvas costs next to nothing on GTK 3. Shown GL canvases: the nav bar on every tab,
  LIVE's canvas and MonitorRow on LIVE, the pane and SETUP lists, the Overview grid, the drawer's
  menu while open.
- **Web, any canvas:** a bitmap of width × height × 4 at the device pixel ratio, which a hidden
  canvas kept. Headless Chrome, 1280 × 800 at 2×, the simulator through the gateway:
  SETUP 23.6 MB of bitmaps (12.8 shown), CONFIG 35.2 MB (12.9 shown): CONNECT's device list
  (7.9 MB) stayed for the whole session, SETUP's list (12.1 MB) after a switch to CONFIG.
  nv's `web-canvas-release` gives a hidden canvas's bitmap back: SETUP 12.8, CONFIG 12.9 MB; a
  pushed page leaves none below it. A native widget instead of a canvas saves its bitmap too
  (the nav rail 0.7 MB, the drawer's menu 2.8 MB while open).
- **macOS, iOS, Android, Windows:** not measured; a plain canvas there is a view that draws.

## Order by speed and memory

1. **nv web: hidden canvases give their bitmaps back.** Done on `web-canvas-release`.
2. **nv Linux: one GL context and nanovg context for every GL canvas.** Done on
   `gl-shared-context` for GTK 3 on Wayland (the AM62's EGL subsurfaces). The consumer app in the VM,
   three runs each: malloc on LIVE 147.6–147.7 → 145.5–145.7 MB, back on CONNECT 143.9–144.5 →
   141.7–141.8 MB; RSS 4–5 MB lower. LIVE shows two GL canvases (chart, nav rail), so ~2 MB per
   GL canvas past the first. GtkGLArea (GTK 4, GTK 3 on X11) keeps a context per area: GDK makes
   them, and nanovg_gl's VAO can't be shared across contexts.
3. **nv: tap row**, then **consumer: the nav bar** (a GL canvas on every tab) **and the drawer**, then
   the marker pills with the pane bar. The tap row is done on `tap-row` (`Container.on_tap`, every
   backend; clicked on macOS, the web, GTK 3 and 4, Windows and Android, iOS built only). The
   drawer is native rows on the consumer app `native-part3`: GTK 3 in the VM, opening it adds 0.2–0.3 MB
   of RSS against 7.3–9.3 MB for the drawn one (three runs each); malloc on CONNECT +0.1 MB (its
   rows are built with the shell). The nav bar is native too (three bars: one rail serves both
   sides): no memory gain on GTK 3 (RSS on LIVE within noise; the bars' widgets ~170 KB). Its real
   cost is the icons, 512² bitmaps (1 MB each decoded) shown at 30 pt, the same drawn or native:
   decoding to the shown size would save ~5 MB. Drawer and bar clicked through in the consumer app on
   macOS, the web, GTK 3 and 4, Windows, the Android emulator and a Pixel 8a (real input); on the
   iOS simulator and an iPhone 12 mini driven by smoke steps (no touch injection there). The marker
   pills, the DISCONNECTED list and the pane bar are native on the consumer app `master` (`a0e1c6a`,
   `2bcd967`).
4. **nv: scroll view**, then the device list, the results and legend dialogs. The scroll view is
   done on `scroll-view` (`Scroll`, `docs/notes/widgets.md`): the core lays the child out once and
   the platform scrolls it, so scrolling costs the core no layout, callback or allocation. Its
   tests: the core's (`scroll_test.odin`: layout, a classic bar, `max_height`, `scroll_to`, a dead
   handle, the tester's drag / wheel / `tester_scroll_until`) and the example's
   (`test_controls_scroll`). Clicked through on macOS (AX scroll, then a tap), GTK 4 and 3 in the
   VM (wheel and click), Windows in the VM (wheel, a scroll before layout, click), the web
   (headless Chrome: wheel and click) and the Android emulator (swipe, a scroll before layout,
   tap); the iOS simulator by screenshots only (no touch injection). Merged to nv `main`
   (`b6481be`). The legend dialog is native rows in a `Scroll` on the consumer app `master` (`9d16a62`;
   macOS smoke and a GTK 3 shot in the VM). The results dialog stays drawn (unbounded rows; above).
   The device list waits for its own nv step: pull-to-refresh on a `Scroll`, replacing a
   `Scroll`'s child, and the walkthrough overlay's copy of a row. Pull-to-refresh is done on nv
   branch `scroll-refresh` (`Scroll.on_refresh`, Material's indicator on every platform, touch
   and the macOS touchpad; `docs/notes/widgets.md`), with real input on every backend but iOS
   (no simulator touch here), merged to nv `main` (`ffab4cb`). Replacing a `Scroll`'s child is done on nv branch `scroll-rebuild` (`Scroll.build` / `scroll_rebuild`: each child in a scope of its own, freed once replaced), rebuilt by tap and pull on every backend (the iPhone by hand) with memory flat over hundreds of rebuilds. The walkthrough step stays one drawn canvas (the row copy, the tint, the card) over the native list: nv's part is `Canvas.see_through` (Windows drew every canvas opaque; now a layered window for those that ask), done on nv branch `see-through`. Next: the device list on native rows in the consumer app, the walkthrough step a see-through canvas layer over it.
5. **nv: radio**, then `Ed_List`; the CONFIG list only if it measures no worse than its canvas.
   The radio is done on `radio` (`Toggle_Kind.Radio`, `docs/notes/widgets.md`): each stands alone
   (no native grouping; AppKit's is kept off by a holder view each), the user only turns it on, and
   the app turns the rest of its group off. Tests: `test_toggle_radio`, `test_tester_radio`, the
   example's `test_stock_controls` (a Wi-Fi / Ethernet / USB group on the Stock controls page).
   Clicked through on macOS (AX: the radios' native values, a repeat click, no AppKit grouping with
   the app's group logic off), GTK 4 and 3 in the VM, Windows in the VM, the web (headless Chrome)
   and the Android emulator (taps, the checked state from uiautomator); the iOS simulator by a
   screenshot only (no touch injection). `Ed_List` is native on the consumer app `native-edlist`: one
   proc still serves the six dialogs (seven lists), each tile a tap row in a `Scroll`, a native
   radio (`ed_radio_item`) or checkbox (`ed_check_item`) where the dialog has one; every tile is
   built (a property's options, an enum's names, the grid's devices: tens, not thousands). Tests:
   consumer's existing dialog tests unchanged, plus `test_enum_options_are_radios` and
   `test_grid_devices_checkboxes`. macOS smoke (`options=12`) and GTK 3 in the VM (a real click on
   a radio picks it); GTK's light card drew unchecked radios dark, fixed in NV_CSS. Merged to
   The consumer app `master` (`68e24a4`). Real clicks on a row's text on every platform found a Stack
   bug: a label in a Stack inside a tap row swallowed the press on Android, GTK 3 and Windows
   (nv `eb600c2`); clicked through after the fix on macOS, GTK 4 and 3, Windows, the web and the
   Android emulator (iOS by smoke steps only).
   The CONFIG list, measured on 2026-12-13 with a stand-in (n tap rows of an icon, a title and a
   trailing ⋮, 48 high, in a fullscreen `Scroll`, against one canvas drawing the same rows; GTK 3 in
   the VM, two runs each): native rows first cost ~45 MB more at every n, GTK 3's `GtkViewport`
   pixel cache (an offscreen copy of the Scroll's view at the 2x scale), which every overflowing
   `Scroll` on GTK 3 paid. nv's GTK 3 Scroll now scrolls a `GtkLayout` instead (`gtk3-scroll-layout`;
   clicked through: scroll to the end before layout, wheel, a tap). After it: RSS 172.9 / 172.4 MB
   native against 171.8 / 171.1 MB canvas at 200 rows, ~+10 MB at 500 (~20 KB a row); GTK 4 within
   noise. Build plus layout 21 ms (200 rows) and 47 ms (500) native against ~1 ms for the canvas,
   before GTK realises and draws the widgets. By this step's rule (no worse than its canvas) the
   CONFIG list stays drawn.
6. The rest as below, each measured on GTK 3 and the web before it lands.

## Proposed order (before the measurements)

1. **consumer, no nv change:** the FB options dialog, the pane bar, the legend dialog. Each with its
   widget tests, `appbuild check` / `test`, `cycle:simulator:3`, a GTK 3 screenshot.
2. **nv: tap row**, then **consumer: the drawer, the marker pills** (the pane bar's markers go with
   them).
3. **nv: scroll view**, then **consumer: the results dialog, the device list**.
4. **nv: radio**, then **consumer: `Ed_List`** (all six dialogs at once, one proc).
5. **consumer: the CONFIG list**, measured against the canvas on the AM62 (GTK 3) before it lands:
   it is the one large, non-virtualised page here.
6. **nv: plain icon / icon over title**, then **consumer: the disconnected list**; the nav bar and the
   Topology / Overview pill only after the open decision (M2 look or platform look).

Each nv step follows `native_gaps_plan.md`'s rules: a failing core test first, the mock and the
headless tester, `nvbuild ci`, a click-through per backend, `docs/notes` updated. The AM62 budget
(UI thread on LIVE within +5 %, RSS after start within +2 MB) holds at the end.

If all of it lands: 25 → 14 canvases, the 14 that stay drawn above.
