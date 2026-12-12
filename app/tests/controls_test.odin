package app_tests

// The Controls demo page (app/controls_demo.odin).

import "core:testing"
import nv "../../nv"
import app ".."

@(test)
test_controls_styles :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.tester_tap(w, nv.find_tooltip("Controls"))
	nv.expect_finds(w, nv.find_text("Centred"))
	nv.expect_finds(w, nv.find_type("FilledButton"), 2)
	nv.expect_finds(w, nv.find_type("TextButton"), 2)
	nv.expect_finds(w, nv.find_type("OutlinedButton"), 2)

	// The disabled button turns on with the Enable button.
	e, _ := nv.tester_element(w, nv.find_text("Disabled"))
	testing.expect(t, e.disabled)
	testing.expect(t, !nv.tester_tap(w, nv.find_text("Disabled")))
	nv.tester_tap(w, nv.find_text("Enable"))
	e, _ = nv.tester_element(w, nv.find_text("Disabled"))
	testing.expect(t, !e.disabled)

	// Icon buttons (and the bar's Back): found by key and tooltip, one disabled, one a title glyph.
	nv.expect_finds(w, nv.find_type("IconButton"), 11)
	testing.expect(t, nv.tester_tap(w, nv.find_key("star")))
	testing.expect(t, nv.tester_tap(w, nv.find_tooltip("Star")))
	disabled := 0
	for b in nv.tester_find(w, nv.find_type("IconButton")) do if b.disabled do disabled += 1
	testing.expect_value(t, disabled, 1)
	glyph, _ := nv.tester_element(w, nv.find_text("?"))
	testing.expect_value(t, glyph.type, "IconButton")

	// The tap rows (test_stock_controls taps one by its label): the Text card's own button doesn't
	// open the page.
	nv.expect_finds(w, nv.find_type("InkWell"), 2)
	nv.expect_finds(w, nv.find_within(nv.find_key("stock-row"), nv.find_text("Stock controls…")))
	testing.expect(t, nv.tester_tap(w, nv.find_within(nv.find_at(nv.find_type("InkWell"), 1), nv.find_type("IconButton"))))
	nv.expect_finds(w, nv.find_text("Centred"))

	// The delete dialog's text buttons close it.
	nv.tester_tap(w, nv.find_text("Delete…"))
	nv.expect_finds(w, nv.find_text("Delete the recording?"))
	nv.tester_tap(w, nv.find_text("Delete"))
	nv.expect_finds_nothing(w, nv.find_text("Delete the recording?"))
}

@(test)
test_stock_controls :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.tester_tap(w, nv.find_tooltip("Controls"))
	nv.tester_tap(w, nv.find_text("Stock controls…"))
	nv.expect_finds(w, nv.find_type("Switch"))
	nv.expect_finds(w, nv.find_type("Checkbox"))

	// The checkbox disables the switch.
	nv.tester_tap(w, nv.find_type("Checkbox"))
	e, _ := nv.tester_element(w, nv.find_type("Switch"))
	testing.expect(t, e.disabled)

	// The slider's value shows in the label.
	nv.tester_slide(w, nv.find_type("Slider"), 75)
	nv.expect_finds(w, nv.find_text("Volume 75"))

	nv.tester_select(w, nv.find_type("DropdownButton"), 3)
	testing.expect_value(t, nv.tester_text(w, nv.find_type("DropdownButton")), "Extra large")

	nv.tester_tap(w, nv.find_text("More…"))
	items := nv.tester_menu_items(w)
	testing.expect_value(t, len(items), 5)
	testing.expect(t, nv.tester_menu_checked(w, "Pinned") && !nv.tester_menu_checked(w, "Share"))
	testing.expect(t, nv.tester_menu_choose(w, "Share"))
	testing.expect(t, nv.tester_menu_items(w) == nil)
}
