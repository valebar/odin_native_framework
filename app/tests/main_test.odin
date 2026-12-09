package app_tests

// Widget tests of the example app in nv's headless tester (nv/tester.odin): the root page's
// filter, its dialogs and a detail page, and the Scaffold demo. A package of their own, so app
// builds never compile them.

import "core:fmt"
import "core:testing"
import nv "../../nv"
import app ".."

ASSETS :: #directory + "/../assets"

// The state main makes; freed with its bitmaps and font.
test_state :: proc() -> ^app.State {
	s := new(app.State)
	s.items = 10_000
	return s
}

test_state_free :: proc(s: ^app.State) {
	delete(s.visible)
	for st in s.strokes do delete(st)
	delete(s.strokes)
	nv.bitmap_free(s.logo)
	nv.bitmap_free(s.swatch)
	nv.font_free(s.font)
	free(s)
}

@(test)
test_home_filter :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.expect_finds(w, nv.find_text("Native List"))
	nv.expect_finds(w, nv.find_text("10000 of 10000 items, twice"))
	nv.expect_finds(w, nv.find_text("Item 0"), 2) // both lists
	nv.expect_finds(w, nv.find_text("Draw here (0 strokes)"))

	nv.tester_enter_text(w, nv.find_text("Filter by number"), "9999")
	nv.expect_finds(w, nv.find_text("1 of 10000 items, twice"))
	nv.expect_finds(w, nv.find_text("Item 9999"), 2)
	nv.expect_finds_nothing(w, nv.find_text("Item 0"))

	// A stroke on the canvas, then Clear empties the filter and the strokes.
	nv.tester_drag(w, nv.find_text("Draw here (0 strokes)"), 40, 10)
	nv.expect_finds(w, nv.find_text("Draw here (1 strokes)"))
	nv.tester_tap(w, nv.find_text("Clear"))
	nv.expect_finds(w, nv.find_text("10000 of 10000 items, twice"))
	nv.expect_finds(w, nv.find_text("Draw here (0 strokes)"))
	testing.expect_value(t, nv.tester_text(w, nv.find_widget(s.filter)), "")
}

@(test)
test_home_dialogs :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))

	// Tip: non-modal, so the page stays usable under it.
	nv.tester_tap(w, nv.find_text("Tip"))
	nv.expect_finds(w, nv.find_text("Type digits to filter both lists."))
	nv.expect_finds(w, nv.find_hit(nv.find_text("Filter by number")))
	nv.tester_tap(w, nv.find_text("Got it"))
	nv.expect_finds_nothing(w, nv.find_text("Type digits to filter both lists."))

	// Ask: modal, its own field focused; Apply copies the digits into the filter.
	nv.tester_tap(w, nv.find_tooltip("Ask"))
	nv.expect_finds(w, nv.find_text("Filter items"))
	nv.expect_finds_nothing(w, nv.find_hit(nv.find_text("Filter by number")))
	nv.tester_enter_text(w, nv.find_text("Digits"), "42")
	nv.tester_tap(w, nv.find_text("Apply"))
	nv.expect_finds_nothing(w, nv.find_text("Filter items"))
	testing.expect_value(t, nv.tester_text(w, nv.find_widget(s.filter)), "42")
	nv.expect_finds(w, nv.find_text(fmt.tprintf("%d of 10000 items, twice", len(s.visible))))
	testing.expect(t, len(s.visible) < 10_000)
}

@(test)
test_detail_page :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))

	nv.tester_tap(w, nv.find_at(nv.find_text("Item 5"), 0))
	nv.expect_finds(w, nv.find_text("Item 5, level 1"))
	nv.expect_finds(w, nv.find_tooltip("Back"))
	nv.tester_tap(w, nv.find_text("Edit")) // a text action
	nv.expect_finds(w, nv.find_text("Item 5 (editing)"))
	nv.tester_tap(w, nv.find_tooltip("Done"))
	nv.expect_finds(w, nv.find_text("Item 5"))

	nv.tester_tap(w, nv.find_text("Push another"))
	nv.expect_finds(w, nv.find_text("Item 5, level 2"))
	nv.tester_back(w)
	nv.expect_finds(w, nv.find_text("Item 5, level 1"))

	// The page's own Back asks first; Leave pops it.
	nv.tester_tap(w, nv.find_text("Back"))
	nv.expect_finds(w, nv.find_text("Leave page?"))
	nv.tester_tap(w, nv.find_text("Stay"))
	nv.expect_finds(w, nv.find_text("Item 5, level 1"))
	nv.tester_tap(w, nv.find_text("Back"))
	nv.tester_tap(w, nv.find_text("Leave"))
	nv.expect_finds(w, nv.find_text("Select a row for details"))
}

@(test)
test_scaffold_demo :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.tester_tap(w, nv.find_tooltip("Scaffold"))
	nv.expect_finds(w, nv.find_text("Tapped 0 times"))

	// The FAB counts and shows a SnackBar whose Undo takes it back; it hides after 4 s.
	nv.tester_tap(w, nv.find_type("FloatingActionButton"))
	nv.expect_finds(w, nv.find_text("Tapped 1 times"))
	nv.expect_finds(w, nv.find_text("Count is 1"))
	nv.tester_tap(w, nv.find_text("Undo"))
	nv.expect_finds(w, nv.find_text("Tapped 0 times"))
	nv.expect_finds_nothing(w, nv.find_text("Count is 1"))
	nv.tester_tap(w, nv.find_type("FloatingActionButton"))
	nv.tester_pump(w, 4000)
	nv.expect_finds_nothing(w, nv.find_text("Count is 1"))

	// The drawer's buttons switch tabs (the tab bar's Home is under the scrim meanwhile).
	nv.tester_tap(w, nv.find_text("Open drawer"))
	nv.expect_finds(w, nv.find_text("Menu"))
	nv.tester_tap(w, nv.find_hit(nv.find_text("Profile")))
	nv.expect_finds_nothing(w, nv.find_text("Menu"))
	nv.expect_finds(w, nv.find_text("NEW"))
	profile, _ := nv.tester_element(w, nv.find_at(nv.find_type("Tab"), 2))
	testing.expect_value(t, profile.value, nv.Auto_Value.On)
	nv.tester_tap(w, nv.find_at(nv.find_type("Tab"), 0))
	nv.expect_finds(w, nv.find_text("Tapped 1 times"))
}

@(test)
test_home_relaunch_theme_keyboard :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))

	// Android's relaunch rebuilds the root: the filter starts empty again, the strokes stay.
	nv.tester_enter_text(w, nv.find_text("Filter by number"), "42")
	nv.tester_drag(w, nv.find_text("Draw here (0 strokes)"), 40, 10)
	nv.tester_tap(w, nv.find_at(nv.find_text("Item 42"), 0))
	nv.expect_finds(w, nv.find_text("Item 42, level 1"))
	nv.tester_relaunch(w)
	nv.expect_finds(w, nv.find_text("10000 of 10000 items, twice"))
	nv.expect_finds(w, nv.find_text("Draw here (1 strokes)"))
	testing.expect_value(t, nv.tester_text(w, nv.find_widget(s.filter)), "")

	// The Theme action goes Light, then Dark: the header follows, the teal hint keeps its color.
	clear, _ := nv.tester_style(w, nv.find_text("Clear"))
	testing.expect_value(t, clear.text.weight, nv.Weight.Semibold)
	nv.tester_tap(w, nv.find_tooltip("Theme"))
	nv.tester_tap(w, nv.find_tooltip("Theme"))
	testing.expect(t, nv.theme_dark())
	header, _ := nv.tester_style(w, nv.find_widget(s.header))
	testing.expect_value(t, header.text.color, nv.theme_palette().text)
	hint, _ := nv.tester_style(w, nv.find_text("Select a row for details"))
	testing.expect_value(t, hint.text.color, nv.Color{0, 0.55, 0.5, 1})

	// With the keyboard up the page still fits, the lists shrinking.
	before, _ := nv.tester_element(w, nv.find_widget(s.list))
	nv.tester_set_keyboard_inset(w, 300)
	after, _ := nv.tester_element(w, nv.find_widget(s.list))
	testing.expect(t, after.rect[3] < before.rect[3])
	nv.expect_finds(w, nv.find_hit(nv.find_text("Filter by number")))
}
