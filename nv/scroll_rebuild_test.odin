#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:slice"
import "core:testing"

@(private = "file")
Rebuild_Page :: struct {
	scroll:  Scroll_Handle,
	count:   int, // rows the next build makes
	builds:  int,
	first:   Label_Handle,  // the last build's first row
	button:  Button_Handle, // the last build's button, which rebuilds with one row more
	clicked: int,
}

// A Scroll built from `count` 20-point rows and a button under a 20-point header.
@(private = "file")
rebuild_page :: proc(p: ^Rebuild_Page) -> Page {
	return {title = "R", user = p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Rebuild_Page)(user)
		p.scroll = scroll_create({user = p, build = proc(user: rawptr, s: Scroll_Handle) -> View {
			p := (^Rebuild_Page)(user)
			p.builds += 1
			rows := make([]Flex_Child, p.count + 1, context.temp_allocator)
			for i in 0 ..< p.count {
				l := label_create({text = fmt.tprintf("b%d r%d", p.builds, i)})
				if i == 0 do p.first = l
				rows[i] = {view(l), 0}
			}
			p.button = button_create({title = fmt.tprintf("more %d", p.builds), user = p, on_click = proc(user: rawptr) {
				p := (^Rebuild_Page)(user)
				p.clicked += 1
				p.count += 1
				scroll_rebuild(p.scroll)
			}})
			rows[p.count] = {view(p.button), 0}
			return view(column_create(rows))
		}})
		return view(column_create({{view(label_create({text = "Head"})), 0}, {view(p.scroll), 1}}))
	}}
}

// The new child takes the old one's place in the same scroll view and is laid out; the old one's
// widgets are freed with their scope, so the live views are the page's and the new child's only.
@(test)
test_scroll_rebuild_replaces_child :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Rebuild_Page{count = 2}
	run(rebuild_page(&p))
	mock_page_size(400, 100)
	testing.expect_value(t, p.builds, 1)
	views := mock.views // 2 rows, the button, their column, the head, the scroll, the page's column
	old_first := p.first
	testing.expect_value(t, state(old_first).label.text, "b1 r0")

	mock_log_clear()
	callback_enter()
	p.count = 4
	scroll_rebuild(p.scroll)
	testing.expect(t, state(old_first) != nil) // freed once the outermost callback returns
	callback_exit()
	expect_log(t, "label_init b2 r0", "label_init b2 r1", "label_init b2 r2", "label_init b2 r3", "button_init more 2", "flex_create Vertical 5",
		"scroll_child flex -> flex", "scroll_content 400 112 in 400 80", "place flex 0 0 400 112",
		"place label b2 r0 0 0 400 20", "place label b2 r1 0 20 400 20", "place label b2 r2 0 40 400 20",
		"place label b2 r3 0 60 400 20", "place button more 2 0 80 400 32",
		"release flex", "release button more 1", "release label b1 r1", "release label b1 r0") // after the layout
	testing.expect_value(t, p.builds, 2)
	testing.expect(t, state(old_first) == nil) // a dead handle
	testing.expect_value(t, state(p.first).label.text, "b2 r0")
	testing.expect_value(t, mock.views, views + 2)

	// Back to two rows: the views are what they were.
	callback_enter()
	p.count = 2
	scroll_rebuild(p.scroll)
	callback_exit()
	testing.expect_value(t, mock.views, views)
}

// A rebuild from a button in the child it replaces: the old button stays valid until its callback
// returns, then calls nothing more while its views wait for the platform (GTK's idle, Windows'
// WM_NV_DESTROY), which frees them.
@(test)
test_scroll_rebuild_from_its_own_child :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.retire = .Later
	p := Rebuild_Page{count = 1}
	run(rebuild_page(&p))
	mock_page_size(400, 100)
	views := mock.views
	old := p.button
	button_notify(state(old))
	testing.expect_value(t, p.clicked, 1)
	testing.expect_value(t, p.builds, 2)
	testing.expect(t, state(old) != nil) // its scope is parked, not freed
	button_notify(state(old)) // a second tap on the old one, still shown
	testing.expect_value(t, p.clicked, 1)
	testing.expect_value(t, p.builds, 2)

	mock_retire_parked()
	testing.expect(t, state(old) == nil)
	testing.expect_value(t, mock.views, views + 1) // one row more

	button_notify(state(p.button)) // the new child's button works
	testing.expect_value(t, p.clicked, 2)
	testing.expect_value(t, p.builds, 3)
	mock_retire_parked()
}

// Once the page is popped its Scroll rebuilds nothing, its child's widgets call nothing, and the
// page's scope frees the child's with it, also when an old child is still parked.
@(test)
test_scroll_rebuild_popped :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.retire = .Later
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	p := Rebuild_Page{count = 1}
	callback_enter()
	push(rebuild_page(&p))
	callback_exit()
	mock_page_size(400, 100)
	button_notify(state(p.button)) // parks the first child
	testing.expect_value(t, p.builds, 2)
	button := p.button

	callback_enter()
	pop()
	callback_exit()
	button_notify(state(button)) // detached with its page
	testing.expect_value(t, p.clicked, 1)
	callback_enter()
	scroll_rebuild(p.scroll)
	callback_exit()
	testing.expect_value(t, p.builds, 2)
	mock_retire_parked() // the page's scope, which takes the child's, and the parked child's
	testing.expect(t, state(button) == nil)
	mock_log_clear()
}

// A menu at a widget of the replaced child goes with it; one at the page's own stays.
@(test)
test_scroll_rebuild_closes_its_menu :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p := Rebuild_Page{count = 1}
	run(rebuild_page(&p))
	mock_page_size(400, 100)
	callback_enter()
	menu_show({items = {{title = "A"}}}, p.first)
	callback_exit()
	mock_log_clear()
	callback_enter()
	scroll_rebuild(p.scroll)
	callback_exit()
	testing.expect(t, slice.contains(mock.log[:], "menu_close"))

	callback_enter()
	menu_show({items = {{title = "A"}}}, p.scroll)
	callback_exit()
	mock_log_clear()
	callback_enter()
	scroll_rebuild(p.scroll)
	callback_exit()
	testing.expect(t, !slice.contains(mock.log[:], "menu_close"))
	mock_log_clear()
}

// In the tester: the new rows are found, the old ones aren't, and a tap on the new button rebuilds.
@(test)
test_tester_scroll_rebuild :: proc(t: ^testing.T) {
	p := Rebuild_Page{count = 3}
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, rebuild_page(&p))
	expect_finds(w, find_text("b1 r2"))
	testing.expect(t, tester_tap(w, find_text("more 1")))
	tester_pump(w, 1000)
	expect_finds_nothing(w, find_text("b1 r2"))
	expect_finds_nothing(w, find_text("more 1"))
	expect_finds(w, find_text("b2 r3"))
	testing.expect(t, tester_tap(w, find_text("more 2")))
	tester_pump(w, 1000)
	expect_finds(w, find_text("b3 r4"))
}
