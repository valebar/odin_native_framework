#+build-project-name nv
#+build !js
package nv

import "core:strings"
import "core:testing"

// The core lays out a page at the size the backend gives its root, top-down, and the backend
// hears each view's frame once (again only when it changes).
@(test)
test_layout_page_frames :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "P", build = proc(_: rawptr, _: Page_Handle) -> View {
		buttons := row_create({{view(button_create({title = "OK"})), 1}, {view(button_create({title = "Cancel"})), 1}}, spacing = 4)
		return view(column_create({
			{view(label_create({text = "Title"})), 0},
			{view(list_create({})), 1},
			{view(buttons), 0},
		}, spacing = 8))
	}})
	mock_log_clear()
	mock_page_size(400, 600)
	expect_log(t, "place flex 0 0 400 600", "place label Title 0 0 400 20", "place list 0 28 400 532",
		"place flex 0 568 400 32", "place button OK 0 0 198 32", "place button Cancel 202 0 198 32")
	mock_page_size(400, 600)
	expect_log(t)
}

// A Container's min_width / min_height raise its natural size but never squeeze a larger child.
@(test)
test_container_min_size :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	run({title = "P", build = proc(_: rawptr, _: Page_Handle) -> View {
		ok := container_create({child = view(button_create({title = "OK"})), min_width = 64, min_height = 40})
		cancel := container_create({child = view(button_create({title = "Cancel!"})), min_width = 64})
		return view(column_create({{view(row_create({{view(ok), 0}, {view(cancel), 0}})), 0}}))
	}})
	mock_log_clear()
	mock_page_size(400, 600)
	expect_log(t, "place flex 0 0 400 600", "place flex 0 0 400 40", "place container 0 0 64 40", "place button OK 0 0 64 40",
		"place container 64 0 72 40", "place button Cancel! 0 0 72 40")
}

@(private = "file")
Change_Page :: struct {
	a, b: Label_Handle,
	box:  Container_Handle,
}

// A content change, a hide and a new size lay the page out again when the callback ends; only
// what moved is placed.
@(test)
test_layout_relayout_on_change :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Change_Page
	run({title = "P", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Change_Page)(user)
		p.a, p.b = label_create({text = "A"}), label_create({text = "B"})
		p.box = container_create({width = 50})
		return view(row_create({{view(p.a), 0}, {view(p.box), 0}, {view(p.b), 1}}))
	}})
	mock_page_size(300, 100)
	mock_log_clear()

	callback_enter()
	label_set_text(p.a, "AAA")
	expect_log(t, "label_set_text AAA") // not yet: at the end of the callback
	callback_exit()
	expect_log(t, "place label AAA 0 0 24 100", "place container 24 0 50 100", "place label B 74 0 226 100")

	callback_enter()
	view_set_hidden(p.a, true)
	container_set_size(p.box, 80, 0)
	callback_exit()
	expect_log(t, "hide label AAA", "container_set_size 80 0", "place container 0 0 80 100", "place label B 80 0 220 100")
}

// A Layout hears its size from the core before its child is placed, and what it changes in
// on_layout lands in the same layout.
@(test)
test_layout_on_layout_from_core :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Mock_Layout_Page
	defer delete(p.calls)
	run(mock_layout_page(&p))
	mock_page_size(1000, 500)
	testing.expect_value(t, len(p.calls), 1)
	testing.expect_value(t, p.calls[0], [2]f64{1000, 500})
	testing.expect_value(t, g_nodes[p.side.root].rect, Rect{0, 0, 330, 500})
	testing.expect_value(t, g_nodes[view(p.pane)].rect, Rect{330, 0, 670, 500})

	mock_page_size(500, 500) // narrow: the pane hides, the side takes the width
	testing.expect_value(t, len(p.calls), 2)
	testing.expect_value(t, g_nodes[p.side.root].rect, Rect{0, 0, 500, 500})
	testing.expect(t, g_nodes[view(p.pane)].hidden)
}

@(private = "file")
Fab_Page :: struct {
	scaffold: Scaffold_Handle,
}

// The Scaffold's overlay places the FAB at its corner and moves it above a SnackBar.
@(test)
test_layout_scaffold_fab :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Fab_Page
	run({title = "P", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Fab_Page)(user)
		p.scaffold = scaffold_create({body = view(label_create({text = "body"})), fab = {icon = .Add}})
		return view(p.scaffold)
	}})
	mock_page_size(400, 800)
	fab := g_nodes[state(p.scaffold).fab.root]
	testing.expect_value(t, fab.rect, Rect{328, 728, 56, 56})
	snack := g_nodes[state(p.scaffold).snack.root]
	testing.expect(t, snack.hidden, "the SnackBar waits hidden")

	callback_enter()
	scaffold_show_snackbar(p.scaffold, {message = "hi"})
	callback_exit()
	testing.expect_value(t, snack.rect, Rect{8, 744, 384, 48})
	testing.expect_value(t, fab.rect, Rect{328, 672, 56, 56})
}

// A dialog's body is as wide as its card (Dialog.width, at most the page less 16 per side) and as
// high as it needs.
@(test)
test_layout_dialog_body :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	mock_page_size(300, 600)
	callback_enter()
	d := dialog_show({title = "D"})
	callback_exit()
	body := g_nodes[state(d).body]
	testing.expect_value(t, body.rect, Rect{0, 0, 268, 52}) // the title's 20 in 16 of padding
	mock_page_size(1000, 600)
	testing.expect_value(t, body.rect, Rect{0, 0, 320, 52})
	dialog_close(d)
}

// Until a backend places views itself, the core places nothing.
@(test)
test_layout_waits_for_backend :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_backend.core_layout = false
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	mock_page_size(300, 600)
	expect_log(t)
	testing.expect_value(t, g_nodes[view(root.label)].placed, nil)
}

// Only the top page is laid out: a change on a covered page waits until it is on top again.
@(test)
test_layout_covered_page_waits :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Change_Page
	run({title = "P", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Change_Page)(user)
		p.a, p.b = label_create({text = "A"}), label_create({text = "B"})
		p.box = container_create({width = 50})
		return view(row_create({{view(p.a), 0}, {view(p.box), 0}, {view(p.b), 1}}))
	}})
	mock_page_size(300, 100)
	b := Mock_Page{name = "B"}
	callback_enter()
	push(mock_page(&b))
	callback_exit()
	mock_page_size(300, 100)

	callback_enter()
	label_set_text(p.a, "AAA")
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.a)].rect, Rect{0, 0, 8, 100})

	callback_enter()
	pop()
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.a)].rect, Rect{0, 0, 24, 100})
	testing.expect_value(t, g_nodes[view(p.b)].rect, Rect{74, 0, 226, 100})
}

// A covered page the platform shows (iOS's swipe back) is laid out at once, at its new size.
@(test)
test_layout_shown_covered_page :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Change_Page
	run({title = "P", user = &p, build = proc(user: rawptr, _: Page_Handle) -> View {
		p := (^Change_Page)(user)
		p.a, p.b = label_create({text = "A"}), label_create({text = "B"})
		p.box = container_create({width = 50})
		return view(row_create({{view(p.a), 0}, {view(p.box), 0}, {view(p.b), 1}}))
	}})
	mock_page_size(300, 100)
	b := Mock_Page{name = "B"}
	callback_enter()
	push(mock_page(&b))
	callback_exit()
	mock_page_size(300, 100)

	callback_enter()
	label_set_text(p.a, "AAA")
	callback_exit()
	nav_layout_shown(g_nav[0], 500, 80)
	testing.expect_value(t, g_nav[0].size, [2]f64{500, 80})
	testing.expect_value(t, g_nodes[view(p.a)].rect, Rect{0, 0, 24, 80})
	testing.expect_value(t, g_nodes[view(p.b)].rect, Rect{74, 0, 426, 80})
}

@(private = "file")
Bar_Page :: struct {
	lead: Label_Handle,
}

// A bar view is placed at its natural size, again when that changes.
@(test)
test_layout_bar_view :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Bar_Page
	run({title = "P", user = &p, build = proc(user: rawptr, page: Page_Handle) -> View {
		p := (^Bar_Page)(user)
		p.lead = label_create({text = "lead"})
		page_set_bar_leading(page, p.lead)
		return view(label_create({text = "body"}))
	}})
	mock_page_size(300, 100)
	testing.expect_value(t, g_nodes[view(p.lead)].rect, Rect{0, 0, 32, 20})
	callback_enter()
	label_set_text(p.lead, "leading")
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.lead)].rect, Rect{0, 0, 56, 20})

	g_backend.bar_view_height = 12 // the bar's room (iOS): the view and what is inside it get no more
	callback_enter()
	label_set_text(p.lead, "lead")
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.lead)].rect, Rect{0, 0, 32, 12})
}

@(private = "file")
Bar_Swap_Page :: struct {
	a, b, c: Label_Handle,
	page:    Page_Handle,
}

// A bar view set later, with nothing else changing, is still laid out; not while the bar is hidden
// (it would measure as 0 × 0 there), but once it shows.
@(test)
test_layout_bar_setters :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	p: Bar_Swap_Page
	run({title = "P", user = &p, build = proc(user: rawptr, page: Page_Handle) -> View {
		p := (^Bar_Swap_Page)(user)
		p.page = page
		p.a, p.b, p.c = label_create({text = "a"}), label_create({text = "bb"}), label_create({text = "ccc"})
		page_set_bar_leading(page, p.a)
		return view(label_create({text = "body"}))
	}})
	mock_page_size(300, 100)
	callback_enter()
	page_set_bar_trailing(p.page, p.b)
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.b)].rect, Rect{0, 0, 16, 20})

	callback_enter()
	page_set_bar_hidden(p.page, true)
	page_set_bar_leading(p.page, p.c)
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.c)].rect, Rect{})
	callback_enter()
	page_set_bar_hidden(p.page, false)
	callback_exit()
	testing.expect_value(t, g_nodes[view(p.c)].rect, Rect{0, 0, 24, 20})
}

@(private = "file")
Popping_Page :: struct {
	lead: Label_Handle,
}

// An on_layout that pops its page ends that page's layout: the pass goes on with the new top and
// never reads the freed page (its bar view is not placed).
@(test)
test_layout_on_layout_pops :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	mock_page_size(300, 100)
	p: Popping_Page
	callback_enter()
	push({title = "P", user = &p, build = proc(user: rawptr, page: Page_Handle) -> View {
		p := (^Popping_Page)(user)
		p.lead = label_create({text = "lead"})
		page_set_bar_leading(page, p.lead)
		return view(layout_create({child = view(label_create({text = "body"})), on_layout = proc(_: rawptr, _, _: f64) { pop() }}))
	}})
	callback_exit()
	mock_log_clear()
	mock_page_size(300, 100)
	testing.expect_value(t, len(g_nav), 1)
	for line in mock.log do testing.expectf(t, !strings.has_prefix(line, "place label lead"), "placed the popped page's bar view")
}
