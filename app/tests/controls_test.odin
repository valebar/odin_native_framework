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

	// The delete dialog's text buttons close it.
	nv.tester_tap(w, nv.find_text("Delete…"))
	nv.expect_finds(w, nv.find_text("Delete the recording?"))
	nv.tester_tap(w, nv.find_text("Delete"))
	nv.expect_finds_nothing(w, nv.find_text("Delete the recording?"))
}
