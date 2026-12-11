# Native widgets, part 2: nv gaps and the next consumer app moves

Follows `docs/native_widgets_plan.md` (steps 1 to 5, merged 2026-12-11). The consumer app went from 57
canvases to 27. Of those, the charts, map, colour picker and the Canvas_Lists stay (step 4b said no
to native cells). What is left is small controls and bars, and the gaps in nv they hit.

**Branches.** nv: `native-gaps` (worktree `~/testing/odin/odin_native-gaps`). The consumer app:
`native-widgets-step4` (worktree `~/projects/consumer_app-native4`), built with
`NV_ROOT` at the nv worktree.

**Rules for every step:**
- Its own commit(s) with its tests; a core change gets a failing test first.
- nv: `nvbuild ci` passes. The consumer app: `appbuild check` and `test` pass, plus `cycle:simulator:3`.
- A public API change is mirrored in the consumer app in the same round; `docs/notes/api.md` and
  `widgets.md` updated.
- Backend work gets a click-through; the report names the platforms not clicked.
- **Memory and performance:**
  - No per-widget GTK CSS provider, and no whole-theme CSS reload in steady state (only when a new
    distinct style first appears).
  - No continuous canvas redraw for a spinner: a busy state is an nv Progress, which animates
    natively.
  - No allocation per frame in a draw path; tests run with `ODIN_TEST_FAIL_ON_BAD_MEMORY`.
  - The AM62 numbers (step 0) are taken again after step 1 and at the end. Budget against the
    pre-merge build: UI-thread CPU on LIVE within +5 %, RSS after start within +2 MB.

## 0. Baselines

On the AM62 (GTK 3, release, fullscreen), the pre-merge build (`gtk3.pre-merge/`) against the
merged one (`gtk3/`):
- CPU on LIVE View1 for 30 s, twice: the app, its UI thread, Weston, the system. Against the
  the board when it is reachable, else the simulator (noted: its own thread is ~90 % of a core).
- RSS after start, on CONFIG, and after `cycle:simulator:3`.
- CONFIG's first build: the time from the tab switch to its first layout, from the smoke log.

Numbers go into this file. Scripts in `consumer_app/build/vmsync/` (the board loses `/tmp` on
reboot).

**Results (2026-12-11, the board, kiosk stopped; `/opt/consumer-app/bench/meas.sh`).**
Pre-merge is the build `gtk3/` held before the merge; merged is consumer `master` with nv `fc952b2`.

| | Pre-merge | Merged |
|---|---|---|
| LIVE View1, UI thread (4 × 30 s) | 67.5, 67.4, 61.9, 61.8 % | 60.6, 60.7, 60.9, 61.0 % |
| LIVE, whole app | 70.8–78.3 % | 69.5–70.3 % |
| LIVE, Weston | 6.0–6.1 % | 7.7–8.2 % |
| LIVE, system (4 cores) | 22.5–25.0 % | 22.7–23.3 % |
| LIVE, RSS | 226.9–231.7 MB | 230.3–232.5 MB |
| CONFIG idle, UI thread / RSS | 2.3 % / 189.7 MB | 2.4 % / 193.8 MB |
| 4 connect cycles on CONFIG: pool in use | 29.56 MB, flat | 29.69 MB, flat |
| … RSS after cycle 4 | 194.7 MB | 196.1 MB |

The native widgets cost no UI-thread CPU on LIVE and nothing that grows. Weston's ~2 points more
on LIVE is the one difference; checked again after step 1 (fewer CSS restyles).

## 1. GTK Container styles as shared rules (nv, performance)

- *Problem.* `container_linux.odin` gives every Container a `GtkCssProvider` for the whole display
  (`nv-c<N>`); each add or remove restyles the window. The list-cells spike measured a row build of
  2.2 ms with it, 0.27 ms without.
- *Change.*
  - A Container that draws nothing (no colour, border or radius) gets no class and no provider.
  - A decorated one gets a class per distinct decoration in the theme's one provider, like the
    buttons' `nv-b<N>` and the text styles' `nv-s<N>`. A reload only when a decoration is new.
  - `container_set_color` moves the widget to its new decoration's class.
  - The decoration key and the rule text live in a shared file without GTK (`css_rules.odin`), so
    they are tested on every host.
- *Tests.* The rule text for colour / border / radius combinations; one rule for equal decorations;
  none for an undecorated Container.
- *Measure.* the consumer app's CONFIG first build in the VM on GTK 4 and 3, before and after; then the
  AM62.

**Done (`c8fa374`).** The consumer app makes 75 to 100 Containers per screen, 9 to 13 of them decorated;
each had a display-wide provider. Same consumer (`master` 1e2d641), nv `main` against this step:
- VM screenshots of CONFIG and its ⋮ dialog: byte-identical on GTK 3 and 4. UI CPU over
  `cycle:Simulator:4:config:3`: within noise (GTK 3 1.3–1.7 s, GTK 4 1.1 s, both).
- AM62, `cycle:<board>:4:config:5`, UI-thread CPU: 5.91 / 5.96 s → 5.03 / 4.97 s (−16 %).
- AM62, 6 cycles: pool 29.69 MB flat for both; malloc in use 83.63 → 83.45 MB; RSS 193–201 MB
  for both.
- AM62, LIVE View1 UI thread: 58.4–60.3 % → 60.4–61.1 % (4 windows each). Within the budget; LIVE
  creates no Containers, so likely noise, rechecked at step 7.

## 2. Icon buttons and a button colour setter (nv)

- *Change.*
  - `Button_Kind.Icon`: Material's IconButton. No frame, no padding or minimum size, the content
    centred: `icon`, or the title in the style's font (an icon font glyph). A round ink on press
    and hover; greyed when disabled.
  - `button_set_color(h, color)`: a `.Color` part in `Button_Parts` (the lock icon's colour on LIVE
    follows the lock).
- *Backends.* NSButton borderless / UIButton plain / a Button with a borderless ripple and no
  minimum size / a flat circular GtkButton / the painted Win32 button without its frame / a
  `<button class=nv-icon>`.
- *Tests.* `button_set_color` updates its part (mock log); the tester taps an icon button by key and
  tooltip; the automation tree reports it as a button.
- *Click-through.* An icon-button row on the example's Controls page: tap, disabled, colour flip,
  light and dark.

**Done (`bdc37d3` and the tester test after it).** Clicked through on macOS, GTK 4 and 3 (VM,
Mutter input), Android (emulator), Windows (VM) and the web (headless Chrome): the star turns
orange on a tap, Delete is red, Settings greyed, the glyph bold; a round ink on hover or press
(GTK 3 needed its flat hover border cleared; Android's unbounded ripple filled the 48 box, now an
oval mask). iOS (simulator) only looked at: the row renders, no tap. Light mode only on Android and
iOS.

## 3. Text size outside a draw (nv)

- *Change.* `text_size(text, style) -> (width, height)`: what `measure_text` gives inside a draw,
  callable anywhere on the main thread. CoreText, Android's Paint (JNI), Pango on the default font
  map, GDI+ on a screen DC, the web's canvas `measureText`. No cache in nv; the app keeps what it
  needs.
- *Tests.* The mock's metrics, equal to `measure_text`'s.
- *the consumer app.* `marker_label_width` uses it; the estimate and its correction after the first draw
  go.

**Done (`64bbb49`).** A Backend operation (the mock's and tester's metrics are measure_text's). A
temporary check in the example compared `text_size` (called from `post_main`, outside any draw)
with `measure_text` for four styles × four texts: equal on macOS, iOS (simulator), Android
(emulator), Windows (VM), the web and GTK 4. GTK 3 differed until its scratch surface took the
window's scale (the VM's is 2: the canvas's hinted advances are half pixels); equal after.

## 4. Checked menu items (nv)

- *Change.* `Menu_Item.checked`: NSMenuItem state, UIAction `.on`, a checkable Android item, a
  check in the GTK popover row, `MF_CHECKED`, a ✓ on the web. `.Done` as the icon stays as it is.
- *Tests.* The flag reaches the backend (mock log) and `tester_menu_*` reports it.

**Done (`2695023`).** `tester_menu_checked`. Seen on Android, GTK 4 and 3, Windows, the web and
iOS ("✓ Pinned": an action sheet has no check mark). macOS not seen: the popup menu is not in the
AX tree from here (`setState:` on).

## 5. Icons (nv)

- *Change.* `Icon` gains Copy, Upload, Save, Swap, Lock_Reset: Material paths in `svg_path.odin`
  and `nv.js`, SF Symbol names, GTK icon names with the path fallback.
- *Tests.* `test_svg_material_icons` already requires a path for every `Icon`.

**Done (`5c7b962`).** Plus `test_web_icons_match` (nv.js's paths equal Odin's). Seen on macOS,
Android, GTK 4 and 3 and Windows (Lock_Reset is MDL2's plain lock).

## 6. The consumer app moves (`native-widgets-step4`, one commit each)

- **6a.** `connect_page`'s four icon canvases (search, clear, manual close / connect) to Icon
  buttons.
- **6b.** `live_dialogs`' chevron to an Icon button.
- **6c.** The LIVE bar (lock, save, previous, next) to a Row of Icon buttons, with an nv Progress in
  the save's place while saving. Ends the per-frame redraw while saving.
- **6d.** CONFIG's quick save to an Icon button and a Progress; the Topology / Overview pill stays
  drawn (its half-rounded segments have no native equivalent). Ends that redraw too.
- **6e.** The marker bar measures with `text_size`.
- **6f.** COPY TO CLIPBOARD gets `Icon.Copy`; menus whose Flutter items show a check use `checked`.

Each: its widget tests updated in the same commit, `appbuild check` / `test`, `cycle:simulator:3`,
and a GTK 3 screenshot in the VM against the previous build.

**Done (`c95ad84`, `ff159f9`, `8805e88`, `3f5e708`, `6939cbb`, `42f55e8`).** `appbuild check` and
`test` (20 suites) pass after each. VM, GTK 3:
- 6a: `manual` and `search:Sim` match the previous build; a click on ✕ closes the search. The
  search glyph is a Label, not a button.
- 6c / 6d: the buttons are 40 × 40 (the drawn 40 ink) centred in the old slots, so the tap area is
  that circle, not the whole slot. Disabled is nv's greyed state (38 % of the text colour), not
  `swatch.grey`. CONFIG's shot differs from the previous build only in the save glyph's
  anti-aliasing (130 px). On LIVE, the old canvas's lighter box behind the cluster is gone. While
  the add sheet shows, a hidden canvas over the cluster takes taps and closes it, as the drawn bar
  did. The hidden spinner
  is determinate 0, so it draws no frames. New tests: the save swaps to the spinner and back, on
  LIVE and on CONFIG.
- 6e: the fullscreen LIVE markers ("VIEW ONLY", disconnected) match the previous build. The labels
  have their widths before the first draw.
- 6f: the recovery key dialog shows the copy icon. The settings dropdowns and SETUP's folder menu
  use `checked` (checked in the tester, not clicked in the VM).
- `cycle:Simulator:4` stays flat: on LIVE, malloc 144.9 MB (previous build 146.6) with one GL
  canvas fewer; on CONFIG, 95.4 MB (95.1).

## 7. Measure again

Step 0's numbers for the final build, in this file. If the budget is exceeded, find the cause
before anything else lands.

**Results (2026-12-11, the board, kiosk stopped and started again).** Main is `gaps-main` (consumer
`master`, nv `main`); final is `gaps-final` (consumer `42f55e8`, nv `a360aec`), the AM62 release build.
Raw output in `consumer_app/build/vmsync/am62bench/step7.txt`.

| | Main | Final |
|---|---|---|
| LIVE View1, UI thread (4 × 30 s) | 58.2, 59.0, 60.7, 60.6 % | 61.0, 61.1, 58.2, 58.0 % |
| LIVE, whole app | 66.7–70.6 % | 67.2–70.8 % |
| LIVE, Weston | 6.8–8.1 % | 6.4–7.9 % |
| CONFIG idle, UI thread / RSS | 2.4 % / 194.1 MB | 2.4 % / 194.3 MB |
| 6 connect cycles on CONFIG, UI thread | 7.53, 7.63, 7.60 s | 6.83, 6.79, 6.70, 6.81 s |
| RSS after start (cycle 0) | 147.9–151.1 MB, mean 149.3 | 149.9–152.1 MB, mean 150.7 |
| malloc in use after start / cycle 6 | 75.49 / 83.68 MB | 75.42 / 83.79 MB |
| pool in use after cycle 6 | 29.69 MB, flat | 29.73 MB, flat |

Within the budget. LIVE's UI thread is the same: the runs alternate, and Weston is back to the
pre-merge range. Connect cycles cost about 10 % less UI-thread CPU (step 1's CSS rules and the
CONFIG bar). RSS after start is 1.4 MB higher on average, but malloc in use is lower, so that
difference is glibc's free memory, not something held. Nothing grows across cycles. One main run
stalled at cycle 0 (the connect timed out) and is left out.

**Review (2026-12-11).** A code review of both branches; fixed: a cleared button colour kept its
tint on macOS, and Android's themed Default buttons lost the theme's text colour list (since step
2); the web's Icon kind ignored the style's size; GTK's menu check is a bundled icon; the LIVE
bar's barrier (above); marker widths are corrected by the draw again when a web font loads late;
LIVE syncs its bar only on the topics that change it. Not changed: the options chevron's tap area is
its 24 px glyph (wider would move it).

## 8. Letter spacing and line height in `Text_Style`

Material 2's type scale uses both; the consumer app's Flutter source sets `letterSpacing` on 8 texts (the
recovery key fakes it with hair spaces) and `height` 1.45–1.55 on the audit log page, and its
drawn settings rows guess a line height (`settings_page.odin`'s `line_height`).

- *API.*
  - `Text_Style.letter_spacing: f64`: points after every character, the last too (Flutter's
    `letterSpacing`, CSS's). Negative tightens.
  - `Text_Style.line_height: f64`: a multiple of `size` (Flutter's `height`). A line box is
    `line_height × size` high, the font's ascent and descent scaled to fill it (Flutter's
    proportional leading); lines are that far apart. 0 is the font's own.
  - Both inherit when 0, like `size` (so 0 can't undo a theme's value).
  - Labels and canvas text only. Buttons, inputs, controls, list rows and the bar ignore both:
    the core clears them when it merges those widgets' styles (a Win32 Edit or Button can't space
    letters).
- *Performance.* The canvases' text caches key on the new fields (Apple's lines and measures,
  Windows' formats, Android's Paint state, the web's font boxes). Spacing is the platform's
  where it has it (CoreText kern, `Paint.setLetterSpacing`, DirectWrite character spacing,
  nanovg, canvas `letterSpacing`); cairo's toy API spaces glyphs it shapes into a fixed buffer.
  An unspaced draw takes the same path as before. The example's Bench numbers before and after
  on macOS (and Android) for the unspaced workload.

**8a. Core and canvas text.**
- *Change.* The fields and their merge; `text_line_box(ascent, descent, style)` (shared): the
  baseline and height of a line box. `draw_text` / `draw_text_rotated` / `measure_text` /
  `text_size` on the six backends. The mock's and the tester's metrics: 8 per byte plus the
  spacing per rune, the line box `line_height × size`.
- *Tests.* The merge; `text_line_box` (none, taller, shorter, proportional baseline); the mock's
  `measure_text` and `text_size` with both fields; the core clears both for a button / input.
- *Click-through.* A canvas on the example's Controls page draws a line with spacing and a
  three-line block at 1.5, each next to its measured box, on every platform.

**Done.** The example's Text page (Controls → Text…, `NV_DEMO=text`) draws both on a canvas and
a `gpu` one and logs measure_text and text_size: equal, +2.000 a character for spacing 2, boxes
22.5 and 12 for 1.5 and 0.8 × 15, on macOS, iOS (simulator), Android (emulator), the web
(headless Chrome, and its per-character fallback with `letterSpacing` removed), GTK 4 and 3
(VM; GTK 4's GL canvas too) and Windows (VM). Paint and nanovg space between characters only,
so their measures add the last one. `test_cairo_spaced_text` (Linux) checks cairo's glyph path.
Bench on macOS (`NV_DEMO=bench-<kind>`, release, alternating with `main`, 9 runs each): Mixed
1.86 → 1.93 ms, Text 1.43 → 1.39 ms, within the runs' ±0.2; the new Spaced workload (Text with
spacing 1 and line height 1.4) 1.5–2.2 ms.

**8b. Labels.**
- *Change.* macOS / iOS: an attributed string (NSKern, a paragraph style with the line height
  fixed and the baseline raised for proportional leading). Android: `setLetterSpacing` (em) and
  a `LineHeightSpan.Standard` (`NvText`). GTK 4 and 3: Pango attributes (letter spacing; the
  absolute line height from Pango 1.50, looked up at run time), not CSS, so no per-widget rule.
  Windows: a Static can do neither, so a spaced label paints itself (a subclassed Static,
  `ExtTextOutW` with each character's advance; measured from the same extents; wrapped lines
  by the shared `text_break_lines`). Web: CSS.
- *Tests.* The style reaches the label (mock); the tester's label metrics follow the line height
  and spacing; `text_break_lines`.
- *Click-through.* Labels with both, single line and wrapped, beside a canvas drawing the same
  text: the heights equal on every platform.

**Done.** The Text page's labels (`NV_DEMO=text`): "LETTERS 2" plain and with spacing 2, three
lines at 1.5 × 15, a tight one (−0.5, 0.8), two lines at 1.5 in the default size and a wrapping
one (spacing 1, 1.5). Frames: spaced +18 everywhere; three lines 67.5 (68 where frames are whole
px: GTK, Windows); tight 12; wrapped two lines 45 (three on GTK 3, whose VM font is wider);
the line boxes match the canvas's beside them. Measured on macOS (automation snapshot), the web
(DOM rects), Android (uiautomator), GTK 4 and 3 (a temporary log in `_view_place`), Windows
(automation snapshot); iOS by screenshot only. Platform quirks: Paint and Pango space between
characters only, so a positive spacing adds an end padding / margin; GTK 3 measures a spaced
non-wrapping label two lines high (GTK 3.24.52, Pango 1.57; reproduced without nv), which an
ellipsizing label avoids; GDI's character extra is whole px and DrawText ignores it, hence
`ExtTextOutW`. The tight label clips its glyphs' tops at the frame, as Flutter's Text does.

**8c. The consumer app.** The recovery key's `letter_spacing = 2` (the hair spaces go); the storing
panel's and SETUPS' letter spacing; the audit log page's line heights; the settings rows' line
height from `measure_text`. Widget tests updated, `appbuild check` / `test`, `cycle:simulator:3`,
a GTK 3 screenshot against the previous build.

**Done** (the consumer app `text-spacing`). The recovery key's label spaces by 2 (`spaced_key` gone); the
audit about page's body, secondary, name and example styles carry 1.5 / 1.45 / 1.55 / 1.45
(`Theme_Audit_Pages.heights`) and its line boxes come from them; its code runs take the base's
box, so they share its baseline (they sat about 2.5 high before; both faces' baselines are at
0.79 of a box), the background the box's lower 80%; its section labels space by 1.2; the settings
subtitles' line is `measure_text`'s (Open Sans 14: 19.1 for the guessed 20). The storing panel
and the SETUPS title are not ported yet, so they have nothing to space. `appbuild check` and
`test` (2486) pass; `cycle:simulator:3` holds its pool at 29.65 MB; the recovery dialog, the
about page and settings compared before and after on macOS (E2E mode, so the stores stay in
memory) and on Windows (VM, the same E2E run), and the about page and settings on GTK 3 (VM,
host captures). On Windows `appbuild test` fails 5 `sftp_repository_test` widget tests ("still
drawing after 10000 ms") with master's files too, and the recovery key's Container fill
(`shadow_26`, translucent) paints opaque black behind the label there, before and after. `NV_COMMIT` stays until
nv's branch is merged.
