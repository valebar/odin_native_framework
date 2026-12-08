#+build-project-name nv
#+build !js
package nv

// The widget tester (tester.odin over tester_backend.odin), driven as an app's tests drive it.

import "core:fmt"
import "core:strings"
import "core:testing"

// A counter: a label, an Add button, a field echoed into a label, and a Reset action.
Tt_Counter :: struct {
	count:     int,
	submits:   int,
	popped:    bool,
	label:     Label_Handle,
	echo:      Label_Handle,
	field:     Input_Handle,
	box:       Container_Handle,
}

tt_counter_page :: proc(c: ^Tt_Counter) -> Page {
	return {title = "Counter", build = tt_counter_build, user = c, on_pop = proc(user: rawptr) { (^Tt_Counter)(user).popped = true }}
}

tt_counter_build :: proc(user: rawptr, page: Page_Handle) -> View {
	c := (^Tt_Counter)(user)
	page_set_actions(page, {{title = "Reset", icon = .Refresh, user = c, on_click = proc(user: rawptr) {
		c := (^Tt_Counter)(user)
		c.count = 0
		label_set_text(c.label, "0")
	}}})
	c.label = label_create({text = "0"})
	add := button_create({title = "Add", user = c, on_click = proc(user: rawptr) {
		c := (^Tt_Counter)(user)
		c.count += 1
		label_set_text(c.label, fmt.tprint(c.count))
	}})
	c.echo = label_create({text = "Hi"})
	c.field = input_create({placeholder = "Name", user = c,
		on_change = proc(user: rawptr, text: string) { label_set_text((^Tt_Counter)(user).echo, fmt.tprintf("Hi %s", text)) },
		on_submit = proc(user: rawptr, _: string) { (^Tt_Counter)(user).submits += 1 },
	})
	c.box = container_create({child = view(column_create({{view(c.label), 0}, {view(add), 0}}))})
	return view(column_create({{view(c.box), 0}, {view(c.field), 0}, {view(c.echo), 0}}, spacing = 8))
}

@(test)
test_tester_finds_and_taps :: proc(t: ^testing.T) {
	c: Tt_Counter
	w := tester_begin(t)
	tester_run(w, tt_counter_page(&c))
	expect_finds(w, find_text("0"))
	expect_finds(w, find_text("Counter")) // the bar's title
	expect_finds(w, find_type("ElevatedButton"))
	testing.expect_value(t, tester_text(w, find_widget(c.label)), "0")

	testing.expect(t, tester_tap(w, find_text("Add")))
	testing.expect(t, tester_tap(w, find_text("Add")))
	expect_finds(w, find_text("2"))
	expect_finds_nothing(w, find_text("0"))
	testing.expect(t, tester_tap(w, find_tooltip("Reset")))
	expect_finds(w, find_text("0"))

	// Inside the Container, not the field; the label is the first Label on screen after the title.
	expect_finds(w, find_within(find_widget(c.box), find_text("Add")))
	expect_finds_nothing(w, find_within(find_widget(c.box), find_kind(.Field)))
	testing.expect_value(t, tester_text(w, find_at(find_kind(.Label), 1)), "0")
	testing.expect_value(t, tester_text(w, find_at(find_kind(.Label), -1)), "Hi")
	testing.expect(t, !tester_tap(w, find_text("Hi")), "a label takes no tap")

	tester_end(w)
	testing.expect(t, c.popped, "the root's on_pop runs at the end")
	testing.expect(t, g_backend.run == mock_backend.run, "the tester puts the mock back")
}

@(test)
test_tester_enter_text :: proc(t: ^testing.T) {
	c: Tt_Counter
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_counter_page(&c))
	expect_finds(w, find_text("Name")) // the empty field's placeholder
	testing.expect(t, tester_enter_text(w, find_text("Name"), "Ada"))
	expect_finds(w, find_text("Hi Ada"))
	testing.expect_value(t, tester_text(w, find_widget(c.field)), "Ada")
	testing.expect_value(t, c.submits, 0)
	tester_enter_text(w, find_widget(c.field), "Bo", submit = true)
	expect_finds(w, find_text("Hi Bo"))
	testing.expect_value(t, c.submits, 1)
	expect_finds(w, find_text_containing("Bo"), 2) // the field and the echo
}

Tt_Nav :: struct {
	pops:   int,
	closes: int,
}

tt_nav_root :: proc(n: ^Tt_Nav) -> Page {
	return {title = "Home", user = n, build = proc(user: rawptr, _: Page_Handle) -> View {
		open := button_create({title = "Open", user = user, on_click = proc(user: rawptr) {
			push({title = "Detail", user = user, on_pop = proc(user: rawptr) { (^Tt_Nav)(user).pops += 1 },
				build = proc(user: rawptr, _: Page_Handle) -> View { return view(label_create({text = "Detail body"})) }})
		}})
		ask := button_create({title = "Ask", user = user, on_click = proc(user: rawptr) {
			dialog_show({title = "Sure?", modal = true, dismissible = true, user = user,
				on_close = proc(user: rawptr) { (^Tt_Nav)(user).closes += 1 },
				buttons = {{title = "Yes", on_click = proc(_: rawptr, d: Dialog_Handle) { dialog_close(d) }}}})
		}})
		return view(column_create({{view(open), 0}, {view(ask), 0}}))
	}}
}

@(test)
test_tester_navigation :: proc(t: ^testing.T) {
	n: Tt_Nav
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_nav_root(&n))
	expect_finds_nothing(w, find_tooltip("Back"))
	tester_tap(w, find_text("Open"))
	expect_finds(w, find_text("Detail body"))
	expect_finds(w, find_within(find_type("AppBar"), find_text("Detail")))
	expect_finds_nothing(w, find_text("Open")) // the page below doesn't show
	testing.expect(t, tester_tap(w, find_tooltip("Back")))
	testing.expect_value(t, n.pops, 1)
	expect_finds(w, find_text("Open"))

	tester_tap(w, find_text("Open"))
	tester_back(w)
	testing.expect_value(t, n.pops, 2)
	expect_finds(w, find_text("Home"))
}

// A page with fewer actions leaves none of the root's in the bar.
@(test)
test_tester_bar_actions_shrink :: proc(t: ^testing.T) {
	n: Tt_Nav
	w := tester_begin(t)
	defer tester_end(w)
	root := tt_nav_root(&n)
	root.actions = {{title = "One", icon = .Add, user = &n, on_click = proc(user: rawptr) { (^Tt_Nav)(user).closes += 100 }}, {title = "Two", icon = .Info}}
	tester_run(w, root)
	expect_finds(w, find_tooltip("One"))
	tester_tap(w, find_text("Open"))
	testing.expect_value(t, len(g_headless.bar.children), 4) // back, menu, leading, trailing
	expect_finds_nothing(w, find_tooltip("One"))
	testing.expect(t, !tester_tap_at(w, 400 - 48 - 24, 28), "nothing of the root's bar is left there")
	testing.expect_value(t, n.closes, 0)
	tester_back(w)
	expect_finds(w, find_tooltip("One"))
}

@(test)
test_tester_modal_dialog :: proc(t: ^testing.T) {
	n: Tt_Nav
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_nav_root(&n))
	tester_tap(w, find_text("Ask"))
	expect_finds(w, find_text("Sure?"))
	expect_finds(w, find_text("Open"))                       // still there,
	expect_finds_nothing(w, find_hit(find_text("Open")))     // under the scrim
	tester_back(w) // ignored under a modal dialog
	expect_finds(w, find_text("Sure?"))

	tester_tap(w, find_text("Yes"))
	testing.expect_value(t, n.closes, 1)
	expect_finds_nothing(w, find_text("Sure?"))

	tester_tap(w, find_text("Ask"))
	testing.expect(t, tester_tap_at(w, 4, 300), "the scrim takes the tap")
	testing.expect_value(t, n.closes, 2) // dismissible
}

Tt_List :: struct {
	selected: int,
}

tt_list_page :: proc(l: ^Tt_List) -> Page {
	return {title = "List", user = l, build = proc(user: rawptr, _: Page_Handle) -> View {
		return view(list_create({
			count = proc(_: rawptr) -> int { return 100 },
			item = proc(_: rawptr, i: int) -> Item { return {fmt.tprintf("Item %d", i), fmt.tprintf("row %d", i)} },
			on_select = proc(user: rawptr, i: int) { (^Tt_List)(user).selected = i },
			user = user,
		}))
	}}
}

@(test)
test_tester_list :: proc(t: ^testing.T) {
	l := Tt_List{selected = -1}
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_list_page(&l))
	// 544 points of page at 44 a row: rows 0 to 12, the last cut.
	expect_finds(w, find_text("Item 0"))
	expect_finds(w, find_text("Item 12"))
	expect_finds_nothing(w, find_text("Item 13"))
	expect_finds(w, find_type("ListTile"), 13)
	expect_finds(w, find_within(find_type("ListTile"), find_text("row 3")))
	tester_tap(w, find_text("Item 3"))
	testing.expect_value(t, l.selected, 3)

	testing.expect(t, tester_drag(w, find_type("ListView"), 0, -440))
	expect_finds_nothing(w, find_text("Item 0"))
	expect_finds(w, find_text("Item 10"))
	testing.expect_value(t, tester_find(w, find_type("ListView"))[0].scroll.before, 440)
	testing.expect(t, tester_scroll_until(w, find_text("Item 80"), find_type("ListView")))
	tester_tap(w, find_text("Item 80"))
	testing.expect_value(t, l.selected, 80)
	// A finder in temp memory outlives the drags, which free it.
	testing.expect(t, tester_scroll_until(w, find_text(fmt.tprintf("Item %d", 95)), find_type("ListView")))
	tester_drag(w, find_type("ListView"), 0, -10000) // stops at the end
	expect_finds(w, find_text("Item 99"))
}

Tt_Canvas :: struct {
	canvas: Canvas_Handle,
	downs:  int,
	moves:  int,
	last:   [2]f64,
	frames: int, // draws left that ask for another
	draws:  int,
	keys:   int,
}

tt_canvas_page :: proc(c: ^Tt_Canvas) -> Page {
	return {title = "Canvas", user = c, build = proc(user: rawptr, _: Page_Handle) -> View {
		c := (^Tt_Canvas)(user)
		c.canvas = canvas_create({
			user = c,
			on_draw = proc(user: rawptr, p: ^Painter, w, h: f64) {
				c := (^Tt_Canvas)(user)
				c.draws += 1
				fill_rect(p, 0, 0, w, h, {1, 1, 1, 1})
				draw_text(p, fmt.tprintf("taps %d", c.downs), 10, 10)
				auto_region(p, .Control, w - 50, 10, 40, 40, tooltip = "Star")
				if c.frames > 0 {
					c.frames -= 1
					canvas_redraw(p.canvas)
				}
			},
			on_pointer = proc(user: rawptr, kind: Pointer, x, y: f64) {
				c := (^Tt_Canvas)(user)
				if kind == .Down do c.downs += 1
				if kind == .Move do c.moves += 1
				c.last = {x, y}
				canvas_redraw(c.canvas)
			},
			on_key = proc(user: rawptr, key: Key, down: bool) -> bool {
				if down do (^Tt_Canvas)(user).keys += 1
				return true
			},
		})
		return view(c.canvas)
	}}
}

@(test)
test_tester_canvas :: proc(t: ^testing.T) {
	c: Tt_Canvas
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_canvas_page(&c))
	testing.expect(t, !tester_send_key(w, .Enter), "no focus yet")
	expect_finds(w, find_text("taps 0"))
	testing.expect_value(t, c.draws, 1)
	// "taps 0" is 48 × 15 at (10, 10) of the canvas, which starts under the bar.
	e, _ := tester_element(w, find_text("taps 0"))
	testing.expect_value(t, e.rect, [4]f64{10, 66, 48, 15})
	tester_tap(w, find_text("taps 0"))
	testing.expect_value(t, c.last, [2]f64{34, 17.5})
	expect_finds(w, find_text("taps 1"))
	expect_finds(w, find_tooltip("Star"))

	testing.expect(t, tester_drag(w, find_widget(c.canvas), 30, 0, ms = 160))
	testing.expect_value(t, c.downs, 2)
	testing.expect(t, c.moves > 1)
	testing.expect_value(t, c.last, [2]f64{230, 272})
	testing.expect_value(t, tester_now(w), 160)

	// Settling draws until the canvas stops asking, 16 ms a frame.
	c.frames = 5
	canvas_redraw(c.canvas)
	draws, now := c.draws, tester_now(w)
	testing.expect(t, tester_settle(w))
	testing.expect_value(t, c.draws - draws, 6)
	testing.expect_value(t, tester_now(w) - now, 96)

	tester_tap(w, find_text("taps 2"))
	testing.expect(t, tester_send_key(w, .Enter), "a tap gives a canvas with on_key the focus")
	testing.expect_value(t, c.keys, 1)
}

// A canvas with only on_key still takes the focus from a tap, as on the platforms.
@(test)
test_tester_key_only_canvas :: proc(t: ^testing.T) {
	keys := 0
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "Keys", user = &keys, build = proc(user: rawptr, _: Page_Handle) -> View {
		return view(canvas_create({user = user, on_draw = proc(_: rawptr, _: ^Painter, _, _: f64) {},
			on_key = proc(user: rawptr, _: Key, down: bool) -> bool {
				if down do (^int)(user)^ += 1
				return true
			}}))
	}})
	tester_tap_at(w, 200, 300)
	testing.expect(t, tester_send_key(w, .Enter))
	testing.expect_value(t, keys, 1)
}

Tt_Async :: struct {
	fired:  int,
	status: int,
	body:   string,
}

@(test)
test_tester_timers_and_http :: proc(t: ^testing.T) {
	a: Tt_Async
	w := tester_begin(t, {http = proc(user: rawptr, url: string) -> (int, []u8) {
		if url == "https://x/ok" do return 200, transmute([]u8)string("fine")
		return 404, nil
	}})
	defer tester_end(w)
	tester_run(w, {title = "Async", user = &a, build = proc(user: rawptr, _: Page_Handle) -> View {
		post_after(500, proc(user: rawptr) { (^Tt_Async)(user).fired += 1 }, user)
		post_main(proc(user: rawptr) { (^Tt_Async)(user).fired += 10 }, user)
		http_get({url = "https://x/ok", user = user, on_done = proc(user: rawptr, status: int, body: []u8) {
			a := (^Tt_Async)(user)
			a.status = status
			a.body = string(body) == "fine" ? "fine" : "?"
		}})
		return view(label_create({text = "async"}))
	}})
	testing.expect_value(t, a.fired, 0)
	tester_pump(w)
	testing.expect_value(t, a.fired, 10)
	testing.expect_value(t, a.status, 200)
	testing.expect_value(t, a.body, "fine")
	tester_pump(w, 499)
	testing.expect_value(t, a.fired, 10)
	tester_pump(w, 1)
	testing.expect_value(t, a.fired, 11)
}

Tt_Scaffold :: struct {
	scaffold: Scaffold_Handle,
	undos:    int,
}

tt_scaffold_page :: proc(s: ^Tt_Scaffold) -> Page {
	return {title = "Tabs", user = s, build = proc(user: rawptr, _: Page_Handle) -> View {
		s := (^Tt_Scaffold)(user)
		s.scaffold = scaffold_create({
			tabs = {{title = "Home", icon = .Home, body = view(label_create({text = "Home body"}))},
				{title = "Favorites", icon = .Star, body = view(label_create({text = "Fav body"}))}},
			fab = {icon = .Add, user = s, on_click = proc(user: rawptr) {
				s := (^Tt_Scaffold)(user)
				scaffold_show_snackbar(s.scaffold, {message = "Added", action = "Undo", user = s,
					on_action = proc(user: rawptr) { (^Tt_Scaffold)(user).undos += 1 }})
			}},
			drawer = view(label_create({text = "Drawer item"})),
		})
		return view(s.scaffold)
	}}
}

@(test)
test_tester_scaffold :: proc(t: ^testing.T) {
	s: Tt_Scaffold
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_scaffold_page(&s))
	expect_finds(w, find_text("Home body"))
	expect_finds_nothing(w, find_text("Fav body"))
	home, _ := tester_element(w, find_text("Home"))
	testing.expect_value(t, home.value, Auto_Value.On)
	tester_tap(w, find_text("Favorites"))
	expect_finds(w, find_text("Fav body"))
	expect_finds_nothing(w, find_text("Home body"))

	tester_tap(w, find_type("FloatingActionButton"))
	expect_finds(w, find_text("Added"))
	tester_tap(w, find_text("Undo"))
	testing.expect_value(t, s.undos, 1)
	expect_finds_nothing(w, find_text("Added"))
	tester_tap(w, find_tooltip("Add"))
	tester_pump(w, 3999)
	expect_finds(w, find_text("Added"))
	tester_pump(w, 1)
	expect_finds_nothing(w, find_text("Added"))

	expect_finds_nothing(w, find_text("Drawer item"))
	tester_tap(w, find_tooltip("Menu"))
	expect_finds(w, find_text("Drawer item"))
	expect_finds_nothing(w, find_hit(find_text("Fav body"))) // under the drawer's scrim
	tester_back(w)
	expect_finds_nothing(w, find_text("Drawer item"))
	tester_tap(w, find_tooltip("Menu"))
	tester_tap_at(w, 390, 300) // the scrim, right of the panel
	expect_finds_nothing(w, find_text("Drawer item"))
}

Tt_Layout :: struct {
	page: Page_Handle,
	size: [2]f64,
}

@(test)
test_tester_resize :: proc(t: ^testing.T) {
	l: Tt_Layout
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "Sized", user = &l, build = proc(user: rawptr, page: Page_Handle) -> View {
		l := (^Tt_Layout)(user)
		l.page = page
		return view(layout_create({child = view(label_create({text = "x"})), user = l,
			on_layout = proc(user: rawptr, w, h: f64) { (^Tt_Layout)(user).size = {w, h} }}))
	}})
	testing.expect_value(t, l.size, [2]f64{400, 544})
	tester_resize(w, 300, 400)
	testing.expect_value(t, l.size, [2]f64{300, 344})
	page_set_bar_hidden(l.page, true)
	tester_pump(w)
	testing.expect_value(t, l.size, [2]f64{300, 400})
	expect_finds_nothing(w, find_type("AppBar"))
}

Tt_File :: struct {
	status: File_Status,
	name:   string,
	size:   int,
	calls:  int,
}

@(test)
test_tester_files_and_platform :: proc(t: ^testing.T) {
	f: Tt_File
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "Files", user = &f, build = proc(user: rawptr, _: Page_Handle) -> View {
		return view(button_create({title = "Open", user = user, on_click = proc(user: rawptr) {
			clipboard_set_text("copied")
			open_url("https://example.com")
			file_open({user = user, on_done = proc(user: rawptr, status: File_Status, name: string, data: []u8) {
				f := (^Tt_File)(user)
				f.calls += 1
				f.status, f.name, f.size = status, name == "a.txt" ? "a.txt" : "?", len(data)
			}})
		}}))
	}})
	testing.expect(t, !tester_answer_file(w, .Ok), "no dialog yet")
	tester_tap(w, find_text("Open"))
	testing.expect_value(t, tester_clipboard(w), "copied")
	testing.expect_value(t, tester_opened_url(w), "https://example.com")
	testing.expect(t, tester_answer_file(w, .Ok, "a.txt", {1, 2, 3}))
	testing.expect_value(t, f.calls, 1)
	testing.expect_value(t, f.name, "a.txt")
	testing.expect_value(t, f.size, 3)
	tester_tap(w, find_text("Open"))
	testing.expect(t, tester_answer_file(w, .Cancelled))
	testing.expect_value(t, f.status, File_Status.Cancelled)
	// A second open replaces the first (.Cancelled); the answer goes to the second.
	tester_tap(w, find_text("Open"))
	tester_tap(w, find_text("Open"))
	testing.expect_value(t, f.calls, 3)
	testing.expect(t, tester_answer_file(w, .Ok, "a.txt", {1}))
	testing.expect_value(t, f.calls, 4)
	testing.expect_value(t, f.status, File_Status.Ok)
	testing.expect_value(t, f.size, 1)
	testing.expect(t, !tester_answer_file(w, .Ok), "none left open")
	tester_tap(w, find_text("Open")) // left open: the root's pop at the end cancels it
	testing.expect_value(t, f.calls, 4)
}

@(test)
test_tester_dump :: proc(t: ^testing.T) {
	c: Tt_Counter
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_counter_page(&c))
	dump := tester_dump(w)
	testing.expectf(t, strings.contains(dump, `Label "0" (0, 56 400×20)`), "dump:\n%s", dump)
	testing.expectf(t, strings.contains(dump, `Chrome IconButton tooltip "Reset"`), "dump:\n%s", dump)
	testing.expectf(t, strings.contains(dump, `Field TextField placeholder "Name"`), "dump:\n%s", dump)
}

@(test)
test_tester_covered_field :: proc(t: ^testing.T) {
	c: Tt_Counter
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_counter_page(&c))
	dialog_show({title = "Over", modal = true})
	tester_pump(w)
	expect_finds_nothing(w, find_hit(find_widget(c.field)))
	// What a failed expectation would report is asked without failing: the field is covered.
	e, _ := tester_element(w, find_widget(c.field))
	testing.expect(t, !e.hit)
	expect_finds(w, find_text("Over"))
}
