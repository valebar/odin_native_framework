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
	nv.expect_finds(w, nv.find_type("TextButton"), 5)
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

	// The radios: one on at a time, a tap on the one that is on does nothing.
	link := proc(w: ^nv.Tester, name: string) -> nv.Auto_Value {
		e, _ := nv.tester_element(w, nv.find_text(name))
		return e.value
	}
	testing.expect_value(t, link(w, "Wi-Fi"), nv.Auto_Value.On)
	nv.tester_tap(w, nv.find_text("Ethernet"))
	nv.tester_tap(w, nv.find_text("Ethernet"))
	testing.expect_value(t, link(w, "Ethernet"), nv.Auto_Value.On)
	testing.expect_value(t, link(w, "Wi-Fi"), nv.Auto_Value.Off)
	testing.expect_value(t, link(w, "USB"), nv.Auto_Value.Off)

	nv.tester_select(w, nv.find_type("DropdownButton"), 3)
	testing.expect_value(t, nv.tester_text(w, nv.find_type("DropdownButton")), "Extra large")

	nv.tester_tap(w, nv.find_text("More…"))
	items := nv.tester_menu_items(w)
	testing.expect_value(t, len(items), 5)
	testing.expect(t, nv.tester_menu_checked(w, "Pinned") && !nv.tester_menu_checked(w, "Share"))
	testing.expect(t, nv.tester_menu_choose(w, "Share"))
	testing.expect(t, nv.tester_menu_items(w) == nil)
}

// The page scrolls; the Pick dialog's rows scroll inside it, and a row below the fold picks.
@(test)
test_controls_scroll :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS, width = 360, height = 400})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.tester_tap(w, nv.find_tooltip("Controls"))
	page := nv.find_type("SingleChildScrollView")
	nv.expect_finds(w, nv.find_hit(nv.find_text("Text…")), 0)
	testing.expect(t, nv.tester_scroll_until(w, nv.find_text("Pick…"), page))
	nv.tester_tap(w, nv.find_text("Pick…"))
	nv.expect_finds(w, nv.find_text("Pick an item"))

	list := nv.find_at(nv.find_type("SingleChildScrollView"), 1)
	e, ok := nv.tester_element(w, list)
	testing.expect(t, ok)
	testing.expect_value(t, e.rect[3], 240)
	testing.expect(t, nv.tester_scroll_until(w, nv.find_text("Item 30"), list))
	testing.expect(t, nv.tester_tap(w, nv.find_text("Item 30")))
	nv.expect_finds_nothing(w, nv.find_text("Pick an item"))
}

// The content builds again from its own Rebuild button and from a pull, keeping the page's state:
// the enabled button stays enabled.
@(test)
test_controls_rebuild :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.tester_tap(w, nv.find_tooltip("Controls"))
	nv.expect_finds(w, nv.find_text("Built 1 times"))
	nv.tester_tap(w, nv.find_text("Enable"))
	testing.expect(t, nv.tester_tap(w, nv.find_text("Rebuild")))
	nv.tester_pump(w, 1000)
	nv.expect_finds_nothing(w, nv.find_text("Built 1 times"))
	nv.expect_finds(w, nv.find_text("Built 2 times"))
	e, _ := nv.tester_element(w, nv.find_text("Disabled"))
	testing.expect(t, !e.disabled)

	testing.expect(t, nv.tester_drag(w, nv.find_type("SingleChildScrollView"), 0, 300))
	nv.tester_pump(w, 1000)
	nv.expect_finds(w, nv.find_text("Built 3 times"))
}

// The Tint button shows a see-through canvas over the page; a tap on it hides it again.
@(test)
test_controls_tint :: proc(t: ^testing.T) {
	s := test_state()
	defer test_state_free(s)
	w := nv.tester_begin(t, {assets = ASSETS})
	defer nv.tester_end(w)
	nv.tester_run(w, app.home_page(s))
	nv.tester_tap(w, nv.find_tooltip("Controls"))
	nv.expect_finds_nothing(w, nv.find_key("tint"))
	testing.expect(t, nv.tester_tap(w, nv.find_text("Tint")))
	nv.expect_finds(w, nv.find_key("tint"))
	nv.expect_finds(w, nv.find_hit(nv.find_text("Centred")), 0) // under the tint
	testing.expect(t, nv.tester_tap(w, nv.find_key("tint")))
	nv.expect_finds_nothing(w, nv.find_key("tint"))
	nv.expect_finds(w, nv.find_hit(nv.find_text("Centred")))
}
