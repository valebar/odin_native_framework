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
