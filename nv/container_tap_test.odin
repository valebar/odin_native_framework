#+build-project-name nv
#+build !js
package nv

// A Container with on_tap (Flutter's InkWell).

import "core:testing"

@(private = "file")
Taps :: struct {
	n: int,
}

// A tap on its label reaches the row; automation reports it as an InkWell, a plain Container not.
@(test)
test_container_tap :: proc(t: ^testing.T) {
	@(static) taps: Taps
	taps = {}
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "T", build = proc(_: rawptr, _: Page_Handle) -> View {
		row := container_create({
			child  = view(label_create({text = "Settings"})),
			padding = {16, 12, 16, 12},
			user   = &taps,
			on_tap = proc(user: rawptr) { (^Taps)(user).n += 1 },
		})
		return view(column_create({{view(row), 0}, {view(container_create({child = view(label_create({text = "Plain"}))})), 0}, {view(container_create({})), 1}}))
	}})
	expect_finds(w, find_type("InkWell"))
	expect_finds(w, find_within(find_type("InkWell"), find_text("Settings")))
	expect_finds_nothing(w, find_within(find_type("InkWell"), find_text("Plain")))
	testing.expect(t, tester_tap(w, find_text("Settings")), "the label's tap is the row's")
	testing.expect(t, tester_tap(w, find_type("InkWell")))
	testing.expect_value(t, taps.n, 2)
	testing.expect(t, !tester_tap(w, find_text("Plain")), "a plain Container takes no tap")
	testing.expect_value(t, taps.n, 2)
}

// A press tints the background with the ink (the theme's text at 12 % when unset) and a release
// takes it off; each change is one update, a repeat none.
@(test)
test_container_press :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	h := state(container_create({color = {1, 1, 1, 1}, on_tap = proc(_: rawptr) {}, ink = {0, 0, 0, 0.5}}))
	plain := state(container_create({color = {0, 0, 1, 1}, on_tap = proc(_: rawptr) {}}))
	callback_exit()
	mock_log_clear()
	testing.expect_value(t, container_fill(h), Color{1, 1, 1, 1})
	container_press_notify(h, true)
	container_press_notify(h, true)
	testing.expect_value(t, container_fill(h), Color{0.5, 0.5, 0.5, 1})
	container_press_notify(h, false)
	testing.expect_value(t, container_fill(h), Color{1, 1, 1, 1})
	expect_log(t, "container_pressed true", "container_pressed false")

	ink := theme_palette().text
	container_press_notify(plain, true)
	f := container_fill(plain)
	testing.expect(t, abs(f.r - ink.r * 0.12) < 1e-6 && abs(f.b - (ink.b * 0.12 + 0.88)) < 1e-6 && f.a == 1, "the theme's ink at 12 %")
	container_press_notify(plain, false)
	mock_log_clear()
}
