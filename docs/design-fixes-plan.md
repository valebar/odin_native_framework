# Framework design fixes: plan

Three problems found in a review of the core (2026-12-07), fixed in this order, each its own
branch. Every step lands with its tests; `odin run tools/nvbuild -- ci` (every target's check plus
the core tests) passes before a step is done, and the consumer app
(`~/projects/consumer_app`) still checks and tests against it.

## 1. Stale handles (branch `handle-liveness`)

**Problem.** Widget handles live in their page's (or dialog's) scope arena; `Page_Handle` and
`Dialog_Handle` on the heap. `scope_live` keeps a dead page's widgets from calling the app, but the
other direction is unchecked: `label_set_text(h, ..)` on a handle whose scope was destroyed writes
into freed memory. The usual way in: a page keeps a handle, starts `http_get` / `post_after` /
`post_main`, the user pops the page, the callback sets the handle. Popping a page and pushing the
same kind again reuses the same addresses, so an address check alone (step 1a) lets the stale handle
set the new page's widgets: only a generation closes it.

**1a. Registry (done, superseded by 1b).** `g_live: map[rawptr]typeid`, checked by every public
proc. Memory-safe, but a dead address reused by the same type passes.

**1b. Generational handles (done).** The app holds values, not pointers:
- `Handle :: struct($T: typeid) {index, gen: u32}` (zero = none); `Label_Handle ::
  Handle(Label_State)` and so on for List, Stack, Container, Layout, Label, Input, Button, Canvas,
  Image, Progress, Scaffold, Page, Dialog. Today's structs are renamed `X_State` (private); the
  backends keep taking `^X_State`.
- `g_slots: [dynamic]Slot{ptr, gen, next_free}` with a free list. Creating a state takes a slot
  (`handle_new`; pages and dialogs on the heap `handle_make`), its scope disposer (or the page /
  dialog free) releases it: the generation goes up, so every old handle to the slot fails.
- `handle_get(h) -> (^T, bool)` checks index, generation and that the slot is in use. Every public
  proc starts with it: a dead or zero handle does nothing, getters return zero values, `view(h)` nil.
  A debug build prints the public proc the app called (`view`, not the per-type proc).
- Callbacks that hand the app a handle (`Build_Proc`'s page, `Dialog.build`, `Dialog_Button.on_click`)
  pass the state's `id`. Core structs that hold widgets made by a public `*_create` keep the handle.
- API change for apps: `^nv.X_Handle` → `nv.X_Handle`, `h != nil` → `h != {}`.
- States are private now, so what apps read from them has accessors: `Painter.canvas` (for
  `canvas_redraw` from `on_draw`), `page_title`, `list_cells_created`, and
  `scaffold_show_snackbar` returns a number that `scaffold_snackbar_shown` reports while it shows.

**Tests** (`nv/handle_test.odin`, mock backend):
- every public setter and getter on handles of a popped, destroyed page: no backend call, zero
  results, no crash (all widget kinds, the page's own setters);
- a detached page's handles (retire `.Later`) still reach the backend, as before;
- a closed dialog's handle and its body's handles do nothing;
- a slot released and taken by a new handle of the same type: the old handle fails, the new one
  works (the case 1a missed); a pop and a push of the same page: the old page's handles leave the new
  page alone;
- the zero handle does nothing; a generation that would wrap skips zero;
- `mock_end` fails when a slot is still in use after teardown.

The consumer app: migrated on its branch `nv-generational-handles` (the sed above, `nil` → `{}`, the
accessors; `ed_field_view` takes `on_change`, `config_header` keeps its box width); verified with
`odin run tools/appbuild -- check` and `-- test`, and the `cycle:simulator:3[:live]` smoke runs.

**1c. Row / Column handles (done).** A plain `View` kept past its page still reached the backend:
`row_create` / `column_create` returned one, and `view_set_hidden`, `page_set_bar_leading` /
`_trailing`, `stack_place` and `view_set_auto` took one. Now:
- `row_create` / `column_create` / `flex_create` return a `Flex_Handle` (`view(h)` embeds it);
- those five procs take any widget handle (`Handle($T)`, resolved through `view`), so a dead one
  does nothing and a debug build names the proc; `page_set_bar_leading(page)` /
  `page_set_bar_trailing(page)` (no widget) or a zero handle remove the bar view, as `nil` did (a
  dead one changes nothing);
- a plain `View` remains only where it is used at once: children (`Flex_Child`, `Stack_Child`,
  `Container.child`, `Layout.child`, `Dialog.content`) and `build`'s return.

Tests (`handle_test.odin`): the dead page's Column, and its other handles, through the five procs do
nothing; `test_flex_handles`: a live Row hides, shows, goes in and out of the bar and is placed in a
Stack by handle, and does nothing once its page is popped.

**1d. `Widget`, a type-erased handle (done).** The procs above take one concrete handle type, so an
app could not keep widgets of different kinds in one collection (the consumer app's shell hides its tab
bodies, a Layout, a Stack and a Column, in a loop). `Widget :: Handle(Any_Widget)`: `widget(h)` checks
`h`, notes its view in the slot (`Slot.view`, cleared when the slot is released) and returns the same
index and generation, so a Widget dies with its widget and goes wherever `Handle($T)` does; `view(w)`
reads the slot's view. Test (`test_widget_handles`): a Label, a Column and a Scaffold as Widgets in
one array hide, go in the bar, are placed and tagged; after the pop and a new page in the same slots,
they do nothing and `widget` of a dead handle is the zero Widget.

**1e. A bar takes only its page's widgets (done).** The bar setters checked that a widget lived,
not whose it was: another page's widget (or a dialog's) in a page's bar left the bar a freed view
once that scope died, and the next chrome update showed it. `handle_new` notes the widget's scope in
its slot (`Slot.scope`) and `bar_view` refuses a widget whose scope is not the page's, or is detached
(the page left the stack: `on_pop`). Test (`test_bar_view_must_be_the_pages`): another page's label
and Widget, and a dialog's, leave both bars as they were, the page's own still goes in, and `on_pop`
can't set the popped page's bar; it fails with the check taken out.

## 2. Smaller backend contract (later branch)

**Problem.** ~80 `Backend` operations × 7 backends (macOS, iOS, Android, GTK 4, GTK 3, Win32,
web): each new mutable property is seven implementations, so few properties are mutable.

**Fix.** Internal only, the public API stays. Move into the core what can be composed from existing
operations (as Scaffold and Progress already are), merge per-widget property setters into one
`*_update(h)` per widget that re-applies the handle's state, and decide per widget, once, whether
it is native or drawn (Windows' owner-drawn bar, FAB and tabs today are ad hoc).

**Tests.**
- Before each merge: a mock test per affected public setter that pins today's observable behaviour
  (the logged backend calls, the handle's state); they must pass unchanged after it.
- New core-composed pieces get mock tests like `scaffold_test.odin`'s.
- `nvbuild check --platform=all` is the contract test: a backend missing or mistyping an operation
  fails to compile.
- Each backend touched: a click-through on the platform (manual; stated per change).

**Progress (branch `backend-contract`).**
- 2a (done): the six `nav_*_changed` ops are one `nav_chrome_changed(e, Chrome_Parts)`.
- 2b (done): `label_update`, `button_update`, `container_update(h, parts)` replace the four setters;
  the iOS / Android / web label and button inits apply their text through their own update. The
  Apple container init and `_container_update(.Size)` still differ (the setter drops the child's
  hugging on a fixed axis, the init doesn't); left as is, since it is layout behaviour.
- 2c (done): `file_open` / `file_save` / `folder_open` are one `file_request(r)`; `file_fail_later`.
- Also merged (not in the plan): `bitmap_set_rgba` into `bitmap_rgba` (makes `b.native` when nil,
  else refills it), `overlay_add` into `overlay_place(.., add)`, `tip_bubble_show` / `_hide` into
  `tip_bubble` (a nil canvas hides it).
- Decided: the Scaffold's FAB and tab bar stay native on every platform.
- Verified: `ci`, the mock tests, the consumer app's check / test, and click-throughs of the whole
  branch on the iOS simulator, the Android emulator, the web (headless Chrome), Linux (GTK 4,
  Ubuntu 26.04 VM) and Windows 11 (VM, built with `--any-odin`: its Odin is dev-2026-12:894cd23ab):
  filter label, detail title / actions / card colour, pop, canvas swatch, the tooltip (the touch
  bubble on iOS / Android / the web, hover elsewhere), Scaffold FAB / SnackBar / drawer; on macOS
  of 2a–2c.
- Afterwards (branch `file-publish-contract`): `file_publish` goes through the contract too
  (`g_backend.file_publish`), so the mock sees it (`test_file_publish_reaches_backend`).
- Not yet: bar leading / trailing / hidden, the menu part, `button_set_title` and
  `container_set_size` are covered by the mock tests only (the example doesn't use them).

## 3. Layout in the core (later branch)

**Problem.** Row / Column / Container / Stack / Layout map onto six native layout engines with
different semantics (GTK: no flex weights, `size_request` a minimum; Apple: priority juggling;
Windows: its own measure). None of it is tested: the mock has no geometry.

**Fix.** A Flutter-style constraint layout in the core: backends measure leaves (text, inputs,
images, the bars) and place native views at frames the core computes; Windows' hand-written layout
is the model. The public API keeps its signatures; behaviour changes where engines deviated.
Decide explicitly: negative Container margins (the consumer app's `ed_bleed` uses them on Darwin) and
whether a Container clips.

**Tests.**
- Pure layout tests (no backend): constraints in, frames out, for flex weights and rounding, flex 0
  hugging, cross-axis stretch, hidden children, Container margin / border / padding / fixed size,
  `container_set_size` with 0, Stack alignment and margins, Layout's `on_layout` passes, negative
  margins as decided.
- Mock backend logs `place(view, rect)`, so the existing widget tests also assert frames.
- Per platform: screenshots of the example app and the consumer app's smoke modes before and after,
  compared by hand (not automated); its `when ODIN_OS` layout workarounds audited and removed where
  the core makes them unnecessary.

**Decided.**
- A negative Container margin or padding counts as 0 (a debug build warns), as Flutter asserts;
  `Dialog.padding` replaces what the consumer app's `ed_bleed` did with one on Darwin.
- A Container clips its child to its rounded border box on every platform.
- A Layout's natural size is its child's (Windows' and Flutter's; Apple's had none).
- Each node's view is placed in its parent node's view; a Container's view is its border box, so
  the margin belongs to the parent.

**Steps (branch `core-layout`).**
- 3a: the engine (`node.odin`): natural sizes bottom-up, frames top-down; pure tests.
- 3b: `Dialog.padding`, negative margins → 0; the consumer app's `ed_bleed` replaced.
- 3c: widgets carry nodes; the core lays a page out on its size and on every invalidation, and
  calls `on_layout`; backends get `view_place` / `view_measure` (no-ops until switched); the mock
  logs placements.
- 3d…: one backend at a time places views at the core's frames and drops its native layout.
- Last: the consumer app's `when ODIN_OS` layout workarounds audited.

**Progress (branch `core-layout`).**
- 3a (done): `node.odin` with `node_test.odin` (flex weights and edges, hugging, stretch, hidden,
  overflow, natural sizes, Container insets and fixed size, overlay places, Layout's report).
- 3b (done): `Dialog.padding` (nil = 16): the core pads the body in a Container, the backends'
  cards have none of their own (Windows keeps its 1px border outside it, so its card is 2px taller);
  `container_create` counts a negative margin or padding side as 0. The consumer app's `.Editor`-header dialogs pass
  `{0, 16, 0, 16}` and `ed_column` pads all but the header, so the Divider spans the card
  everywhere. Verified: `ci`, the consumer app's check / test, the example's Tip dialog measured on macOS
  (AX frames) and the web (headless Chrome), identical to `main`.
- 3c (done): widgets carry nodes (`g_nodes`), the core lays out pages (`nav_layout_notify`) and
  dialog bodies at the outermost `callback_exit` and calls `on_layout`; `Backend.core_layout` /
  `view_place` / `view_measure` (stubs in `node_native.odin`, `core_layout` off on every real
  backend, so nothing changes on a device); the mock places and measures (`node_page_test.odin`:
  page frames, relayout on a change, on_layout, the Scaffold's FAB, dialog bodies, the off switch).
  Not laid out by the core yet: the bars' leading / trailing views.
- 3d web (done): `core_layout` on for js; `node_web.odin` places (`js_place`) and measures
  (`js_measure`), `nv_web_resize` sizes the pages, `nv_web_fonts` re-measures; nv.css lost its
  flexbox / grid layout, the Container is one div (inset-shadow border), the Layout observer is
  gone. Core: only the top page is laid out (a pop re-lays out the page below), bar views at their
  natural size. Verified in headless Chrome against the CSS layout (the committed tree): the
  example's root page, Tip and Filter dialogs, every bar action's page, typing, the Scaffold flow
  (FAB, SnackBar, drawer, tabs, back), viewport resizes, and the consumer app's connecting and connect
  pages (Layout) narrow and wide match frame for frame, except: the dialog border no longer insets
  the body (content 1px further out, as on the other platforms), and a fixed-width Image wider
  than its Column now stretches to it (the CSS min-width let it overflow).
- 3d macOS (done): `core_layout` on for `darwin:default`; `node_macos.odin` sets frames (the
  alignment rect's, on backing pixels) in flipped parents (`NVFlippedView` for Row / Column,
  Container, Layout and the overlay; the content view) and measures leaves by
  `intrinsicContentSize`, else `fittingSize`. NSStackView, the Container's NSBox, NVLayoutView's
  layout pass, the overlay's constraints and the page pinning are gone (the iOS overlay moved to
  `scaffold_ios.odin`); the Container is one layer (background, radius, border, clip); the content
  view's `setFrameSize:` sizes the pages; the dialog card and the bar views' accessories take their
  frames from the core's; the FAB is an `NVFabButton` with Material's intrinsic size. Verified
  against the native layout (this tree before the step) by every view's window frame through lldb:
  the example's root page at three window sizes, Tip and Filter dialogs, every bar action's page,
  push / pop, Theme; the consumer app's connecting, drawer, settings, about, group menu, search and the
  live / setup / config tabs (bar views) match. Differences: the window no longer grows for a page
  wider than it (a 600pt Image now fits a 400pt window, the consumer app's connect page shrinks to 400),
  and the Scaffold demo is laid out right (Auto Layout ended its page short, on `main` too, so the
  FAB and the tab bar sat at the top). Scaffold flow (FAB, SnackBar, drawer, tabs, full screen)
  checked by eye on the new build only.
- 3d iOS (done): `core_layout` on for every Darwin target; `node_ios.odin` sets frames (alignment
  rect, screen pixels, `pixel_rect` shared with macOS, which now rounds a half pixel the same way
  on both edges) in plain holder views (`holder_view_new`) and measures by `intrinsicContentSize`,
  else `sizeThatFits:`. UIStackView, NVContainerView, NVLayoutView, the overlay's constraints, the
  FAB's size constraints and the safe-area pinning are gone (with the Auto Layout helpers only iOS
  used); the page root sits in a holder that `viewDidLayoutSubviews` frames to the safe area (the
  keyboard's inset included); the dialog card and the bar views' wrappers take their sizes from the
  core's (a bar view no taller than `Backend.bar_view_height`, 44, children included); a page
  revealed under the top one (a swipe back) is laid out at once (`nav_layout_shown`); a trait
  change (rotation) re-measures every leaf. Core change: an overlay child's natural
  size is clamped to the space inside the margins (`overlay_span`, `test_node_overlay`), as
  Android, GTK and the old iOS did. Verified on the iPhone 17 simulator against this tree's HEAD by
  every view's window frame through lldb: the example's 20-step walk (dialogs, bar actions,
  push / pop, Bench, Scaffold, drawer, Theme), the FAB / SnackBar, the three tabs, landscape
  (Scaffold, root, dialogs, a dialog open across rotations) and a keyboard-sized safe-area inset;
  The consumer app's connecting, drawer, group menu, search and setups screens. Differences: the
  landscape Add page (Auto Layout crushed its buttons to 0pt), and the consumer app's settings / about bar
  canvas at its natural 30 × 28 instead of UIKit's 44 × 36 (it draws nothing there). Not verified:
  a device, a real on-screen keyboard, the consumer app's live / config tabs' bar views on iOS (the smoke
  modes stop at the setups page there).
- 3d Android (done): `core_layout` on for the android subtarget (`node_native.odin` was
  `linux:default, windows` then); `node_android.odin` puts a view's frame (px edges rounded from dp) into
  its `nv.NvHolderView.Frame` params, and the holder (Row / Column, Container, the overlays, Layout)
  measures each child exactly at it; leaves are measured at most the screen's size (a long text
  wraps as before). Each page's root sits in an `nv.NvPageView` host (the content view, made per
  Activity, owned by the page's scope) whose `onPreDraw` reports its size and cancels that frame.
  LinearLayout weights, `NvContainerView` (margin as padding, an `InsetDrawable`), `NvLayoutView`,
  `NvImageView`'s natural size and the overlay's gravity params are gone; the Container is one
  holder (GradientDrawable background, clip to its outline); the dialog card and the bar views take
  the core's sizes (a bar view no taller than the ActionBar, `bar_view_height` read with the page's
  size, as is the screen size that bounds the leaves' measure); the tab bar's titles are single-line (measured at their own width, "Favorites"
  wrapped and made the bar 14dp taller) and labels no longer wrap (horizontal scrolling: a line per
  "\n" as elsewhere, since the core sizes a label by its lines; wrapping at the placed width would
  need a height-for-width measure in the core, left for later). Verified on the Pixel_10 emulator against this tree's HEAD
  by every view's bounds (uiautomator, 3 px tolerance): the example's walk (dialogs, bar actions,
  push / pop, Bench, Scaffold, drawer, Theme), the FAB / SnackBar, the tabs, landscape, the soft
  keyboard (the page shrinks), theme flips and a relaunch after Back (both rebuild the root), by
  eye on screenshots; the consumer app's connecting, drawer, group menu, settings / about (bar view),
  manual, search, setups and CONFIG (bar view). Differences: the consumer app's connecting column is
  centred at its natural width as on iOS (the LinearLayout stretched it; it looks the same), and
  its search row now shows (the old build focused it but left it hidden). Not verified: a device,
  The consumer app's LIVE (its walkthrough blocks it after a fresh install), a light dialog.
- 3d GTK (done, GTK 4 and 3): `core_layout` on for every backend but Windows (`node_native.odin`
  is `windows` now); `node_linux.odin`'s holder (`gx_holder_new`: GTK 4 a box with a custom
  layout, GTK 3 an `NvHolder` GtkFixed) asks no size and allocates each child at its node's
  `placed` frame, at least its minimum; `view_place` queues the parent's allocation. Row /
  Column, Container (CSS background, border and radius, no padding or margins; GTK 4 offsets the
  frames by the CSS border), Layout and each page's host (`e.native`, which reports the page's
  size) are holders; the overlays are a holder on GTK 4 and a GtkOverlay whose
  `get-child-position` gives the core's frames on GTK 3 (input windows per child). The dialog
  card and the bar views take the core's sizes as size requests. Gone: GtkBox expand flags (flex
  weights now count, so the example's lists split 1:2 as elsewhere), the GTK margins and size
  requests of Container and the overlays, `NvLayout` / `NvContainer` / `NvOverlay` /
  `NVImageArea`, the Image's content size. Verified on the Ubuntu VM (GTK 4.22, GTK 3.24) against
  HEAD by AT-SPI extents and screenshots: root, filter dialog, tip, detail pages (push, edit,
  leave dialog), Scaffold (FAB / SnackBar, drawer, tabs, the Profile Stack), Bench, a maximize
  (the covered root relays out on pop), typing a filter (no placement per keystroke). A page no
  longer grows the window (the old build widened it to the detail photo's 600 px). The consumer app on
  the VM, GTK 4 and 3, eleven smoke modes (connect, drawer, group menu, settings, about, add
  device, search, setups, the three tabs), screenshots like HEAD's. Not verified: GTK 3's
  maximize, the GPU canvas, the header moved into the content (fullscreen / kiosk).
- 3d Windows (done): `core_layout` on everywhere (`node_native.odin` gone); `node_windows.odin`
  places with `SetWindowPos` (px edges rounded from dp) and measures leaves with `measure` (now
  only Static, input, button, FAB, tab bar). Row / Column, Layout and each page's new `NVPage`
  host (`e.native`, a child of the NVNav host below the bar, which reports the page's size) are
  plain holders (`holder_proc`); the Container window is the border box (no margin in its
  paint); the overlay only parents and raises its children. The dialog card takes the core's
  body size plus its 1px border (so it is 2px wider than `dialog_width`, as on GTK); the bar
  views take the core's size, the bar places them. Gone: `flex_layout`, `Flex_Data`,
  `overlay_layout` / `overlay_measure`, `container_layout` / `container_measure`,
  `layout_measure`, `image_measure`, every `flex_relayout_ancestors`. A new child window starts
  at the bottom of the z-order, so the scaffold's scrim raises itself (it hid under the base at
  first). Verified on the Windows 11 VM against HEAD by child-window rects and screenshots: the
  example's root, filter and tip dialogs, typing a filter, detail pages (push, edit, leave
  dialog, push another, pop twice), Scaffold (FAB / SnackBar, drawer, tabs, Profile Stack), a
  wide window, Bench; the consumer app in the same eleven smoke modes, and resized wide (nav rail, two
  panes) and narrow. Rects equal but for 1px centring, the dialog cards' 2px, and Containers'
  border boxes. Not verified: a DPI change, a touch screen, the bar's leading view changing size
  while shown.
