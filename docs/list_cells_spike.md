# Spike 4a: a native list with custom cells

Step 4a of `docs/native_widgets_plan.md`, done on the throwaway branch `list-cells` (from d84991b)
on 2026-12-10. It answers the plan's seven questions with code that runs, measures the result against
the Canvas_List on GTK (and, less reliably, on macOS), and recommends what to do in 4b.

**Status (2026-12-12).** The code stays on `list-cells`, unmerged. The three "worth landing anyway"
items below are on `main`: shared GTK Container CSS rules (`d4d980c`), `Label.wrap` on every backend
(`b58ed9f`) and `Text_Style` line height (`7c47a10`, `8995fae`). The numbers here predate them.

## What was built

- **Core:** `nv/list_cells.odin`, plus small hooks:
  - `Scope.parent` in `scope.odin`.
  - The cells pass in `layout_flush`, in `node.odin`.
  - The label tap fallback in `automation_tap`.
- **macOS backend:** a view-based NSTableView (`nv/list_macos.odin`).
- **GTK 4 backend:** a GtkListView with a signal factory (`nv/list_gtk4_linux.odin`).
- **Headless tester:** a row per cell (`headless_sync_cells` in `nv/tester_backend.odin`).
- **Stubs:** iOS, Android, Windows, the web and GTK 3 compile, but have no cells.
- **Tests:** seven in `nv/list_cells_test.odin`. All 210 nv tests and the 6 app tests pass.
- **Demo:** `app/cells_demo.odin`, the root bar's Cells action (Search icon).
  - About 1015 rows shaped like the consumer app's APPLICATION SETTINGS: six sections repeated 29 times.
  - Each section has a header and tiles with a title, an optional wrapping subtitle, and a trailing
    switch, chevron, value or choice.
  - The rows are built two ways: as native cells, and on a GPU Canvas_List that uses the consumer app's
    row-height formula.
  - `NV_CELLS=canvas|plain|native|both` (with `NV_CELLS_KEEP`, `NV_CELLS_STEP`, `NV_CELLS_FRAMES`)
    opens a page and runs the scroll bench. `app/cells_env.odin` reads these variables, in any build.
- **Two GTK fixes the spike needed:**
  - GTK `Label.wrap` (`_label_measure_wrapped`, `gx_label_wrap`). It was missing on every backend but
    macOS at d84991b, and is still missing on the other four.
  - A GTK Container no longer adds a CSS provider unless it draws something (`container_linux.odin`).
    See the measurements.

`nvbuild check` status:

| Platform | Result |
|---|---|
| macOS | passes |
| Linux (GTK 4 and GTK 3) | passes |
| iOS, Android, Windows, web | fail only on `_label_measure_wrapped`. This gap is already in the base commit (the widget-styles work in progress); the spike's own stubs compile. |

## API sketch

```odin
List :: struct {
	// .. count, item, on_select, item_height (now the estimate), styles as before
	cell:   proc(user: rawptr, row: int) -> View, // build row `row` from nv widgets
	header: proc(user: rawptr, row: int) -> bool, // optional: a section header row (flat index)
	keep:   int,                                  // off-screen rows kept built, by row (0 = none)
}

scoped_new :: proc($T: typeid) -> ^T // per-row data for the cell's callbacks, freed with the cell
list_reload(h)                         // rebuilds the bound cells, forgets the heights and the kept rows
// debug, spike only
list_cell_stats(h) -> List_Cell_Stats   // binds, ms, live, hosts, retired, reused
list_row_measured(h, row) -> f64
list_measure_all(h, width) -> f64      // ms to build and measure every row once
scroll_bench(view, step, frames, on_done, user)
```

How the API works:

- **Cells are layout roots.** `cell` returns the root of an ordinary nv tree (Container, Row, Column,
  Label, Button, ...). It is built with `g_scope_override` set to the cell's own scope.
- **Heights.** The core lays the cell out at the list's width, and the row is
  `node_height_for(cell, width)` tall.
- **Callbacks need per-row data.** Odin has no closures, so a widget in a cell reaches its row
  through `scoped_new` data. `cells_cell` in the demo does this for its switch button.
- **Sections are a flat row index with a `header` predicate.** This maps directly onto NSTableView
  group rows, UITableView sections (with an index mapping), and GtkListView sections from GTK 4.12.

Backend contract additions in `backend.odin`:

- `list_row_resized(h, cell)`: a bound cell's height changed.
- `list_scroll_by` and `bench_start`, for the bench only.

A backend reports each native cell's lifecycle to the core:

1. `list_cell_new(h, host)` when it makes the native cell.
2. `list_cell_bind(c, row, width)` when the cell shows a row. The backend inserts the returned view.
3. `list_cell_unbind(c)` after it took the view out.

The core also exports:

- `list_cell_layout(c, width)` for a width change.
- `list_row_height(h, row)` for lists that ask for heights up front.

## The seven questions

### 1. Cell lifetime against the scope model

**Each bound row gets a child scope.** It is `scope_new()` with `parent = list's scope`, and
`scope_live` now walks the parents. So when the page pops, every cell is detached with it.
`test_list_cells_page_pop` checks this:

- A button in a popped page's cell calls nothing.
- The button dies when the page's scope retires.

**Recycling retires the scope; the cell is rebuilt on every bind.** The scope retires when the native
list reuses or drops the cell:

| Backend | When the scope retires |
|---|---|
| NSTableView | `tableView:didRemoveRowView:forRow:`, and `makeViewWithIdentifier:` handing back a used host |
| GtkListView | the factory's `unbind`, or `bind` on a used host |
| Headless | the row leaving the viewport |

There is no "bind into existing widgets" step: the app's `cell` proc always builds.

- `test_list_cells_scroll_rebinds` checks that a kept handle to a scrolled-out row's button is dead.
- The native hosts are reused: 13 for a 544-point viewport headless, 13 on macOS, 205 to 214 on GTK.

**Ownership details:**

- **GTK:** the cell takes its own reference (`ref_sink`) on the cell view, so the widgets outlive
  their removal from the host until the scope retires at the outermost `callback_exit`.
- **macOS:** `objc_own` already does the same job.
- **Order of disposers:** the backend's disposer runs before the core's, and clears the hosts' back
  pointers. Hosts may outlive the list in NSTableView's reuse queue, or in the GtkListView that unrefs
  them later.

**`List.keep` (added during the spike).** It parks up to N off-screen rows, scope and view intact,
keyed by row. A rebind of the same row takes the parked one instead of building, and the oldest
parked row retires first. `test_list_cells_keep` covers it. Kept rows are never detached, so their
widgets keep working.

**The cost depends on how often the native list binds.**

- NSTableView binds about once per row passed: 1117 binds for 1015 rows down and back.
- GtkListView (GTK 4.22) binds about 9 rows per frame when scrolled 40 points a frame.
  - It keeps about 205 rows bound and keeps unbinding and rebinding the same ones. The trace showed
    rows 205–210 bound, then rows 1–5 again, and so on: 16788 binds for the same trip.
  - The plain title / subtitle list does the same (14117 binds). This is GtkListView's behaviour,
    not the cells'.
- With rebuild-on-bind, a GTK bind is a full rebuild. `keep = 64` absorbs it: 1030 builds and 15750
  reuses for the same trip.
- The cost is the widget creation:
  - GTK: 0.24 to 0.33 ms per row, after the Container fix.
  - macOS: about 1.1 to 1.9 ms per row (unreliable, see measurements).

**Other costs:**

- Every cell's nodes go into `g_nodes`.
- A bind sets `g_layout_dirty`. The spike restores the flag after a bind, because the new nodes are
  the cell's own and already placed. Without that, each bind re-laid out the page and every bound
  cell (205 on GTK).

### 2. Variable row heights

They work. The core measures the row as `node_height_for(cell, width)`, which follows wrapping labels
through `Label.wrap`. There are two kinds of native list:

- **Lists that ask heights up front** (NSTableView's `heightOfRow:`, the headless rows, UITableView
  without self-sizing):
  - They get the measured height, or `item_height` as an estimate for a row never shown.
  - A bind that changes a row's height is reported with `noteHeightOfRowsWithIndexesChanged:`,
    posted to the next main-queue turn (macOS) and animated with duration 0.
  - Scrolling with estimates drifts at the end, as UITableView's does: `test_list_cells_scroll_rebinds`
    needs two flings to reach row 999.
  - Exact heights up front cost one build per row (`list_measure_all`): about 0.21 to 0.27 s for
    1015 rows on GTK.
- **Lists that measure their rows** (GtkListView):
  - The host's measure is `node_height_for` at the `for_size` width, and its allocate places the cell.
  - A content change re-lays the bound cells out in `layout_flush` (`list_cells_flush`), and
    `list_row_resized` calls `queue_resize` on the host (GTK) or notes the row (macOS).
  - `test_list_cells_grow_in_place` checks this: the row grows and the rows below move, without a
    rebuild.

A width change (window resize) drops the cached heights. On macOS the cell host's `setFrameSize:`
lays out again.

### 3. Section headers

Sketched as a flat `header(user, row)` predicate:

| Platform | Header support |
|---|---|
| macOS | `tableView:isGroupRow:`: floating (sticky) group rows, done. |
| iOS | real sections (`numberOfSections`, `viewForHeaderInSection`), sticky in the plain style. This needs a section / row mapping from the flat index, or an API of `sections` plus `rows_in(section)`. |
| GTK | GtkListView sections and the sticky `header-factory` need GTK 4.12+ and a GtkSectionModel. The VM has 4.22. The boards' GTK must be checked (Raspberry Pi OS bookworm ships 4.8). On older GTK, and on GTK 3, a header is only a styled row, which is what the spike does. |
| Android | ListView has only view types (non-sticky header rows). A sticky header would be an overlay that the core moves. |
| Windows | report-view groups (`LVM_ENABLEGROUPVIEW`) don't work with child-window cells (see 7). |
| Web | `position: sticky` in the virtual scroller. |

The demo's headers are 56-point Containers. They match the consumer app exactly, but they are not sticky on
GTK.

### 4. Pull to refresh

| Platform | Native support |
|---|---|
| iOS | `UIRefreshControl` (`tableView.refreshControl`). The only native one. |
| Android | `SwipeRefreshLayout` is AndroidX, which nv's Gradle-free build can't use. A hand-written Java `NvRefreshLayout` (overscroll from ListView's `onOverScrolled`) plus a drawn indicator would be needed. |
| macOS | not a platform idiom. NSScrollView's elastic overscroll is observable (`NSScrollView.didLiveScroll`, a negative clip origin), so a drawn indicator over the list is possible. |
| GTK | none. `GtkScrolledWindow::edge-overshot` / `edge-reached` give the trigger, not the drag distance. |
| Windows | none. |
| Web | none. |

Recommendation: reuse `Refresh_Indicator` from `canvas_list.odin` on a small canvas overlaid on the
list (a Stack), driven by a per-backend overscroll report (`list_overscroll_notify(h, dy, released)`).
The Canvas_List already has the gesture right, on all platforms, with tests. Not built in the spike.

### 5. Reorder drag

| Platform | Native support |
|---|---|
| macOS | NSTableView drag and drop (`pasteboardWriterForRow:`, `validateDrop:`, `acceptDrop:`). |
| iOS | UITableView `moveRowAt` in editing mode, or the drag and drop delegates. |
| Android | ListView has nothing. RecyclerView's ItemTouchHelper is AndroidX. |
| GTK | GtkDragSource / GtkDropTarget per row, hand-made. |
| Windows | nothing (see 7). |
| Web | HTML5 drag and drop, or pointer events. |

Only the two Apple platforms have it. A shared version would be the core's own:

- A long press on a row lifts it into an overlay snapshot (`render_offscreen`).
- The core moves the snapshot and auto-scrolls with `list_scroll_by`.
- On release it calls `on_reorder(from, to)`.

That is a sizeable feature of its own. The consumer app's reorderable list is drawn today. Not built.

### 6. Automation and the tester

Taps and finders work without changes to the app's tests:

- **Finders.** `find_text`, `find_kind`, `tester_tap` and `tester_element` reach widgets inside
  cells, because cell widgets are ordinary registered widgets parented under the row Tv. All seven
  tests use them.
- **Taps.** A tap on a label (or any non-widget) in a cell goes to the first ancestor the backend
  taps: the row, through `list_select`. That is `automation_tap_above`, the spike's one change to
  automation. A button inside the cell is a button.
- **Rows.** Each bound row is a `ListTile` region; the list is a `.Scrollable`.
- **Scrolling.** `tester_scroll` and `tester_scroll_until` scroll it, and rows bind as they show.
- **Keys and tooltips.** `view_set_auto` on a cell widget would carry a key or tooltip as on any
  native view. Not exercised.

**The consumer app's `application_settings_test.odin`** (34 tests) uses `find_text` 46 times, `tester_tap`
22 times, `expect_finds` and `tester_settle`, and one `tester_scroll_until` /
`find_within(find_type("ApplicationSettingsPage"), find_kind(.Scrollable))` / `find_hit`. This is a
reading, not a run. With native cells:

- **33 of 34 should carry over unchanged**, provided the app keeps its tap semantics in `on_select`.
  A tap on a tile's title text selects the row, and `settings_tap` becomes the `on_select` body.
- **The scroll test** needs the page's root tagged `ApplicationSettingsPage` (`view_set_auto`), as
  the pane canvas is today.
- **Hidden rows.** Both lists only show what is in view, so tests that look for rows below the fold
  need `tester_scroll_until` in both.
- **Switch rows.** If a switch becomes a real control in the cell, a tap on the switch itself hits
  the control and not the row. The settings tests tap the title text, so they are unaffected.

### 7. Win32

SysListView32 can't host child windows, and neither can its tile or group views. It would need nv's
own virtual scroller:

- An `NVCellList` window with `WS_VSCROLL`.
- A pool of row host windows, re-parented and `SetWindowPos`ed for the rows in view.
- Wheel and scroll-bar handling, keyboard focus walking the hosts, and UIA for the list and the rows.

The bind and unbind algorithm is exactly what `headless_sync_cells` does in the core today:

1. Compute the row tops from measured heights (or the estimate).
2. Find the range in view.
3. Unbind what left the range.
4. Bind into free hosts.
5. Iterate while the heights changed.

So 4b should move that virtualizer into the core (`list_virtual_sync`) and use it for Windows, the
web (instead of nv.js's own recycler), GTK 3 (which has no widget list: GtkListBox doesn't virtualize)
and the tester. Each backend then gives only a scroll container, the scroll offset and the viewport
size. Selection highlight and hover would be drawn by the row host (a Container colour).

## Measurements

### How they were taken

- **The bench.** `scroll_bench` scrolls the list by 40 points per display frame for 1800 frames,
  turning at the ends. That is down through all 1015 rows (about 66,000 points) and part of the way
  back.
- **GTK timing.** A tick callback on the list scrolls it, in the frame clock's update phase.
  - Work is the time from `before-paint` to `after-paint`: the main thread's layout, snapshot and
    render submission.
  - The interval is the time between `before-paint`s.
- **macOS timing.** No display link fires while the screen is locked. A 16 ms timer step scrolls,
  then forces `layoutIfNeeded`, `displayIfNeeded` and `CATransaction flush`. Work is that step.
- **RSS** is `ps -o rss` about 2 s after start (page open, before the bench) and after the bench.
  One process per mode.
- **Fidelity.** The demo compares every measured native row height with the consumer app's formula as the
  Canvas_List laid it out, at the same width (the `both` mode).
- **Linux setup:** Parallels "Ubuntu 22.04 ARM64" VM on this Mac, GTK 4.22.4, Wayland (Mutter). The
  release build is `-o:speed`, and the debug build was run too. The runner scripts are in
  `build/vm/`, and the logs in `build/vm/*.log` (gitignored).
- **macOS setup:** this Mac, screen locked, release and debug. The logs are in
  `build/macos/mac_*.log`.

### GTK 4 (VM), release

| Mode | Work avg / p95 / max (ms) | Binds (builds) | Live cells | RSS before → after (MB) |
|---|---|---|---|---|
| Canvas_List (`gpu`) | **0.54 / 0.81 / 12.8** | – | – | 262.8 → 262.7 |
| Plain List (title + subtitle) | 1.44 / 2.75 / 86.6 | 14117 | – | 262.1 → 262.0 |
| Native cells, `keep = 0` | 13.5 / 23.7 / 67.3 | 16780 (0.27 ms each) | 206 | 272.6 → 305.4 |
| Native cells, `keep = 64` | **2.62 / 11.3 / 23.3** | 1030 + 15750 reused | 206 (+64 kept) | 278.8 → 307.3 |
| Native cells, `keep = 0`, before the Container fix | 81.9 / 154 / 743 | 16780 (2.2 ms each) | 206 | 263.9 → 322.4 |
| Native cells, `keep = 64`, before the Container fix | 24.3 / 93.3 / 1071 | 1030 | 206 | 277.1 → 309.9 |

- **Debug builds** gave the same picture: `keep = 0` 11.8 / 19.6 ms, `keep = 64` 2.56 / 11.3 ms. The
  time is GTK's, not Odin's.
- **Frame intervals** were 34 to 50 ms on average in every mode, the Canvas_List included, and the
  "late" counts were in the hundreds everywhere. The VM's compositor paced frames at about 20 to
  25 fps, and another agent's window covered most of ours (`build/vm/shot_canvas.png`). So the
  intervals say nothing about the lists. **Compare the work column.**
- **The Container finding.**
  - Every GTK Container added a display-wide `GtkCssProvider` (`nv-c<N>`), and every removal took it
    away again. Each add or remove restyles the whole window.
  - Cells built from Containers (spacers, padding boxes) made a bind cost 2.2 ms and a frame 82 ms.
  - Skipping the provider for an undecorated Container cut that to 0.27 ms and 13.5 ms.
  - A decorated Container in a cell (the section header's background) still pays it. 4b needs a
    shared rule per distinct decoration, not a provider per widget. The same holds for any
    Container-heavy page.
- **Measuring every row once** (`list_measure_all`, release) takes 210 to 270 µs per row: 0.21 to
  0.27 s for 1015 rows.

### macOS, release and debug

The screen was locked, so the process was a background app. Even with an
`NSProcessInfo beginActivityWithOptions:` (no App Nap), the timer intervals were 60 to 260 ms and the
per-bind costs moved by 5× between identical runs (1.8 ms to 10 ms). Take these as ratios only.

| Mode (release) | Work avg / p95 (ms) | Binds | Live | RSS before → after (MB) |
|---|---|---|---|---|
| Canvas_List | 5.3 / 6.0 | – | – | 118.3 → 103.2 |
| Native cells, `keep = 0` | 8.0 / 30.6 | 1117 (1.8 ms each) | 11 | 113.6 → 162.5 |
| Native cells, `keep = 64` | 9.7 / 37.9 | 1053 + 64 reused | 11 | 112.8 → 120.8 |

- The Canvas_List on macOS lays out and draws with CoreGraphics on the main thread. It is not the GPU
  path GTK takes.
- NSTableView recycles well, at about one bind per row passed, so `keep` buys little there.
- An NSTextField-based cell costs about 1 to 2 ms to build, about 5× a GTK one.
- Debug builds:
  - Canvas_List: 8.5 / 30.7 ms.
  - Native cells, `keep = 0`: 13.8 / 62.9 ms, 2.9 ms per bind, RSS 113 → 160 MB.
  - Native cells, `keep = 64`: 12.8 / 75.1 ms, 2.1 ms per bind, RSS 113 → 131 MB.
- A `both` run (the Canvas_List, then the native cells, in one process) gave 46 ms of work per
  frame and 10 ms per bind. That is the same code as the runs above, so it shows how far this machine
  drifts with the screen locked.

### Row-height fidelity against the consumer app's M2 numbers

| Platform | Equal | Within 2 points | Mean abs. difference | Worst |
|---|---|---|---|---|
| GTK 4 (same width) | 725 of 1015 | 928 | 1.34 points | +15 |
| macOS | 725 of 1015 | 725 | 2.43 points | −23 |

- **What matches:** every fixed-height row (headers, and tiles without a subtitle) is exact, because
  their Containers have `height = 56`.
- **What doesn't:** the rows with a wrapping subtitle. The consumer app's formula uses a 20-point line for a
  14-point font (`line_height`). Native labels use the font's own line height: about 17 points on
  macOS, a little more on GTK. nv's `Text_Style` has no line height, so the M2 numbers can't be
  reproduced for multi-line text.
- **Where wrapping differs too:** the trailing widget's width differs (an "OFF" button against the
  59-point drawn switch), so a subtitle can wrap to another line. Examples: `AUTO LOGIN` is 69 points
  natively against 92 by the formula; `SHOW ADVANCED PROPERTIES` is 103 against 92.

### What was not measured

- **The AM62 (PowerVR) board** and any real ARM board. The plan's decision criterion names the AM62,
  and nothing in the spike ran there.
- **iOS, Android, Windows and the web:** analysis only.
- **GTK 3:** stub only.
- **A real on-screen frame rate:** no unlocked macOS display, and the VM is paced by its compositor.
- **A visual check of the native cells.** Only the bench logs; the VM screenshot is mostly covered
  by another window.
- **The consumer app's own tests:** not run against a port. The carry-over count above is a reading.

## Recommendation for 4b

**Don't build it as the vehicle for the consumer app's pane pages now.**

**Performance is short of the bar.** The plan's condition is the app's scroll performance on GTK,
the AM62's PowerVR too. In the VM:

- Native cells with `keep = 64` cost 2.6 ms average and 11 ms p95 of main-thread work per frame.
- The GPU Canvas_List costs 0.54 / 0.81 ms.
- The plain GtkListView alone costs 1.4 / 2.8 ms.
- The AM62's Cortex-A53 cores are several times slower than this VM's (M-series) cores. GTK's p95
  would land well past a 16 ms frame there, while the Canvas_List would likely stay under it.

**Fidelity is short too.** It is exact for fixed-height rows and off for wrapping text until
`Text_Style` gets a line height.

**Most of the rest is a per-platform build.** Sticky headers need GTK 4.12+ and real sections on iOS,
pull to refresh is native on iOS only, reorder is native on Apple only, and Win32 needs a scroller of
its own. Each of these is its own piece of work.

**The tests are not the obstacle:** about 33 of 34 settings tests would carry over.

**Worth landing anyway**, each on its own branch with tests:

1. **GTK Container providers.** A provider per widget restyles the window. Use one shared rule per
   distinct decoration, or none for an undecorated container. This speeds every Container-heavy page
   on GTK today.
2. **`Label.wrap` on GTK** and the other backends that lack `_label_measure_wrapped`. This is part of
   the widget-styles work in progress.
3. **`Text_Style.line_height`**, if the consumer app's M2 text metrics must come out on native labels.

**If 4b is built later** (for apps that want native rows, accessibility and IME inside rows; or once
the AM62 numbers say yes), build it this way:

- **Make `keep` the default** (about 2 screens), or replace rebuild-on-bind with a `bind(user, row,
  cell_data)` update step for apps that hold their widgets. GtkListView's rebinding makes a pure
  rebuild too expensive.
- **Move the virtualizer into the core** (`headless_sync_cells` generalised). Use it on Windows, the
  web, GTK 3 and the tester. Keep NSTableView, UITableView, GtkListView and Android's ListView as
  native recyclers behind the same `list_cell_*` contract.
- **Add a section API** of `sections` plus `rows_in(section)`, mapped to the flat index for GTK and
  NSTableView.
- **Pull to refresh:** `Refresh_Indicator` over the list, fed by `list_overscroll_notify`. Use
  UIRefreshControl on iOS.
- **Reorder:** a core drag over a snapshot, with `on_reorder(from, to)`, as a separate step.

### Test list for 4c, if it is built

Core, with the mock or the tester:

1. Only the rows in view are bound. Each binds once; hosts are reused (`bind_what_shows`, `scroll_rebinds`).
2. A cell's handles die when its row is unbound. A kept handle to a recycled row does nothing.
3. A popped page's cells call nothing before their scope retires, and are gone after; no leaks under
   `tester_end` (`page_pop`).
4. A dialog's list: its cells die with the dialog's scope.
5. A label tap selects the row. A button, field or switch in a cell takes its own tap, and the row
   doesn't select (`taps`).
6. Wrapping labels give rows of their own height, and the rows below are placed under them (`heights`).
7. A content change inside a bound cell resizes the row without a rebuild (`grow_in_place`), and
   `list_row_resized` reaches the backend once per change.
8. A width change re-measures the bound cells and drops the cached heights.
9. `list_reload` rebuilds the bound cells, drops the kept ones and the heights; a shorter count unbinds
   the extra rows.
10. `keep`: a row that comes back is not rebuilt, its widgets still work, and the oldest kept row
    retires first (`keep`).
11. Header rows: `header` is asked; the headless tree reports them as headers; a sticky header stays
    at the top while its section scrolls.
12. Estimated heights: scrolling to the end converges, and the scroll extent is the sum of the
    measured heights once known.
13. `tester_scroll_until` finds a row below the fold, and `find_within(list, ..)` scopes to one list.
14. A cell that builds a nested list or canvas works, and its canvas draws only while bound.
15. Callback context: a warning from inside `cell` names the list, the row and the page.

Each backend gets a click-through:

- Scroll through all rows at 60 fps.
- Grow a row in place.
- Rotate or resize.
- Pop while scrolling.
- Toggle a switch in a row.
- Check selection and keyboard focus, and the screen reader's row and child elements.

Run it on GTK 4 and the AM62 with the same bench as here.
