#+build-project-name nv
#+build !js
package nv

// The widget tester (tester.odin over tester_backend.odin), driven as an app's tests drive it.

import "core:fmt"
import "core:log"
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

// Catches what an action fails with instead of failing the test: what an app's test would see.
Tt_Capture :: struct {
	errors: [dynamic]string,
	saved:  log.Logger,
	count:  int, // t.error_count before
}

// The logger to install (context.logger = ..) until tt_release.
tt_capture :: proc(t: ^testing.T, c: ^Tt_Capture) -> log.Logger {
	c.saved, c.count = context.logger, t.error_count
	return {procedure = proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
		c := (^Tt_Capture)(data)
		if level >= .Error {
			append(&c.errors, fmt.aprintf("line %d: %s", location.line, text))
			return
		}
		c.saved.procedure(c.saved.data, level, text, options, location)
	}, data = c, lowest_level = .Debug}
}

// Takes back the failures counted meanwhile; their messages stay in c.errors.
tt_release :: proc(t: ^testing.T, c: ^Tt_Capture) -> log.Logger {
	t.error_count = c.count
	return c.saved
}

tt_capture_clear :: proc(c: ^Tt_Capture) {
	for e in c.errors do delete(e)
	clear(&c.errors)
}

tt_capture_free :: proc(c: ^Tt_Capture) {
	tt_capture_clear(c)
	delete(c.errors)
}

Tt_Overflow :: struct {
	third: Button_Handle,
	box:   Container_Handle,
}

// A Row of three buttons, 360 points wide plus 2 × 30 of spacing: 20 more than the window's 400.
// Below it a label sharing a Row with a button gets 184 of the 240 it needs.
tt_overflow_page :: proc(o: ^Tt_Overflow) -> Page {
	return {title = "Overflow", user = o, build = proc(user: rawptr, _: Page_Handle) -> View {
		o := (^Tt_Overflow)(user)
		o.third = button_create({title = "Third"})
		row := row_create({{view(button_create({title = "A long title one"})), 0}, {view(button_create({title = "Another long title"})), 0}, {view(o.third), 0}}, spacing = 30)
		cut := row_create({{view(label_create({text = "thirty characters of a label!!"})), 1}, {view(button_create({title = "twenty-five characters!!!"})), 0}})
		return view(column_create({{view(row), 0}, {view(cut), 0}}))
	}}
}

@(test)
test_tester_overflow :: proc(t: ^testing.T) {
	o: Tt_Overflow
	c: Tt_Capture
	defer tt_capture_free(&c)
	w := tester_begin(t)
	defer tester_end(w)
	context.logger = tt_capture(t, &c)
	at := #location()
	tester_run(w, tt_overflow_page(&o))
	tester_pump(w) // reported once, not again while it lasts
	context.logger = tt_release(t, &c)
	testing.expectf(t, len(c.errors) == 2, "%v", c.errors)
	if len(c.errors) == 2 {
		testing.expectf(t, strings.contains(c.errors[0], "a Row overflows by 20 points: its children need 420 and it has 400 (made at "), "%s", c.errors[0])
		testing.expectf(t, strings.contains(c.errors[0], "tester_test.odin("), "the app's line: %s", c.errors[0])
		testing.expectf(t, strings.contains(c.errors[1], `the label "thirty characters of a label!!" is cut: it needs 240 × 20 points and has 184 × 32`), "%s", c.errors[1])
		testing.expectf(t, strings.has_prefix(c.errors[1], fmt.tprintf("line %d:", at.line + 1)), "at the action that showed it: %s", c.errors[1])
	}

	// A hidden child takes no room; shown again, it overflows again.
	tt_capture_clear(&c)
	context.logger = tt_capture(t, &c)
	view_set_hidden(o.third, true)
	tester_pump(w)
	hidden := len(c.errors)
	view_set_hidden(o.third, false)
	tester_pump(w)
	shown := len(c.errors)
	// Wide enough, it fits; a modal dialog's content is checked too.
	tester_resize(w, 500, 600)
	resized := len(c.errors)
	dialog_show({title = "Wide", content = view(label_create({text = "a label of fifty characters, in a dialog 320 wide."}))})
	tester_pump(w)
	context.logger = tt_release(t, &c) // before the expects: the capture would swallow theirs
	testing.expect_value(t, hidden, 0)
	testing.expect_value(t, shown, 1)
	testing.expect_value(t, resized, 1)
	testing.expectf(t, len(c.errors) == 2 && strings.contains(c.errors[1], "is cut: it needs 400 × 20 points and has"), "%v", c.errors)
}

@(test)
test_tester_overflow_allowed :: proc(t: ^testing.T) {
	o: Tt_Overflow
	w := tester_begin(t, {allow_overflow = true})
	defer tester_end(w)
	tester_run(w, tt_overflow_page(&o))
	tester_pump(w)
}

Tt_System :: struct {
	states: [dynamic]App_State,
	quits:  int,
	size:   [2]f64,
}

tt_system_page :: proc(s: ^Tt_System) -> Page {
	return {title = "System", user = s, build = proc(user: rawptr, _: Page_Handle) -> View {
		set_lifecycle_handler(proc(user: rawptr, state: App_State) { append(&(^Tt_System)(user).states, state) }, user)
		set_quit_handler(proc(user: rawptr) { (^Tt_System)(user).quits += 1 }, user)
		return view(layout_create({child = view(label_create({text = "x"})), user = user,
			on_layout = proc(user: rawptr, w, h: f64) { (^Tt_System)(user).size = {w, h} }}))
	}}
}

@(test)
test_tester_system_events :: proc(t: ^testing.T) {
	s: Tt_System
	defer delete(s.states)
	{
		w := tester_begin(t)
		defer tester_end(w)
		tester_run(w, tt_system_page(&s))
		tester_lifecycle(w, .Inactive)
		tester_lifecycle(w, .Paused)
		testing.expectf(t, tt_slice_equal(s.states[:], []App_State{.Inactive, .Paused}), "%v", s.states)

		testing.expect_value(t, s.size, [2]f64{400, 544})
		tester_set_keyboard_inset(w, 300)
		testing.expect_value(t, keyboard_inset(), 300)
		testing.expect_value(t, s.size, [2]f64{400, 244})
		e, _ := tester_element(w, find_text("x"))
		testing.expect_value(t, e.rect, [4]f64{0, 56, 400, 244})
		tester_set_keyboard_inset(w, 0)
		testing.expect_value(t, s.size, [2]f64{400, 544})

		tester_system_quit(w)
		tester_system_quit(w)
		testing.expect_value(t, s.quits, 1)
	}
	// The next test starts without the handlers this one set.
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, {title = "Plain", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "y"})) }})
	tester_lifecycle(w, .Resumed)
	tester_system_quit(w)
	testing.expect_value(t, len(s.states), 2)
	testing.expect_value(t, s.quits, 1)
}

tt_slice_equal :: proc(a, b: []$T) -> bool {
	if len(a) != len(b) do return false
	for x, i in a do if x != b[i] do return false
	return true
}

Tt_Relaunch :: struct {
	builds:    int,
	root_pops: int,
	pops:      int,
	closes:    int,
	label:     Label_Handle,
}

tt_relaunch_page :: proc(r: ^Tt_Relaunch) -> Page {
	return {title = "Home", user = r, on_pop = proc(user: rawptr) { (^Tt_Relaunch)(user).root_pops += 1 },
		build = proc(user: rawptr, _: Page_Handle) -> View {
			r := (^Tt_Relaunch)(user)
			r.builds += 1
			r.label = label_create({text = fmt.tprintf("build %d", r.builds)})
			open := button_create({title = "Open", user = r, on_click = proc(user: rawptr) {
				dialog_show({title = "Note", user = user, on_close = proc(user: rawptr) { (^Tt_Relaunch)(user).closes += 1 }})
				push({title = "Detail", user = user, on_pop = proc(user: rawptr) { (^Tt_Relaunch)(user).pops += 1 },
					build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "Detail body"})) }})
			}})
			return view(column_create({{view(r.label), 0}, {view(open), 0}}))
		}}
}

@(test)
test_tester_relaunch :: proc(t: ^testing.T) {
	r: Tt_Relaunch
	w := tester_begin(t)
	defer tester_end(w)
	tester_run(w, tt_relaunch_page(&r))
	old := r.label
	tester_tap(w, find_text("Open"))
	expect_finds(w, find_text("Detail body"))

	tester_relaunch(w)
	testing.expect_value(t, r.pops, 1)
	testing.expect_value(t, r.closes, 1)
	testing.expect_value(t, r.root_pops, 0)
	testing.expect_value(t, r.builds, 2)
	testing.expect(t, state(old) == nil, "the old root's widgets are gone")
	expect_finds(w, find_text("build 2"))
	expect_finds_nothing(w, find_text("build 1"))
	expect_finds_nothing(w, find_tooltip("Back"))
	expect_finds(w, find_within(find_type("AppBar"), find_text("Home")))
	tester_tap(w, find_text("Open")) // the new root works
	expect_finds(w, find_text("Detail body"))
}

@(test)
test_tester_style :: proc(t: ^testing.T) {
	RED :: Color{1, 0, 0, 1}
	w := tester_begin(t)
	defer tester_end(w)
	theme_set({body = {size = 15}, heading = {size = 20}})
	box: Container_Handle
	tester_run(w, {title = "Styles", user = &box, build = proc(user: rawptr, _: Page_Handle) -> View {
		body := label_create({text = "Body"})
		(^Container_Handle)(user)^ = container_create({child = view(body), color = {0, 0, 1, 1}, radius = 6, border_width = 2, border_color = RED})
		return view(column_create({
			{view((^Container_Handle)(user)^), 0},
			{view(label_create({text = "Head", heading = true})), 0},
			{view(button_create({title = "Red", style = {color = RED, weight = .Medium}})), 0},
			{view(input_create({placeholder = "Field", style = {italic = true}})), 0},
			{view(canvas_create({on_draw = proc(_: rawptr, p: ^Painter, _, _: f64) { draw_text(p, "drawn", 0, 0) }})), 1},
		}))
	}})
	body, _ := tester_style(w, find_text("Body"))
	testing.expect_value(t, body.text.size, 15)
	testing.expect_value(t, body.text.weight, Weight.Regular)
	testing.expect_value(t, body.text.color, PALETTE_LIGHT.text)
	head, _ := tester_style(w, find_text("Head"))
	testing.expect_value(t, head.text.size, 20)
	testing.expect_value(t, head.text.weight, Weight.Bold)
	red, _ := tester_style(w, find_text("Red"))
	testing.expect_value(t, red.text.color, RED)
	testing.expect_value(t, red.text.weight, Weight.Medium)
	field, _ := tester_style(w, find_text("Field"))
	testing.expect(t, field.text.italic)
	title, _ := tester_style(w, find_within(find_type("AppBar"), find_text("Styles")))
	testing.expect_value(t, title.text.weight, Weight.Bold)
	testing.expect_value(t, title.text.size, 20)
	b, _ := tester_style(w, find_widget(box))
	testing.expect_value(t, b, Tester_Style{background = {0, 0, 1, 1}, border_color = RED, border_width = 2, radius = 6})

	// Dark: the default text color follows, the app's own does not.
	tester_set_system_dark(w, true)
	body, _ = tester_style(w, find_text("Body"))
	testing.expect_value(t, body.text.color, PALETTE_DARK.text)
	red, _ = tester_style(w, find_text("Red"))
	testing.expect_value(t, red.text.color, RED)

	c: Tt_Capture
	defer tt_capture_free(&c)
	context.logger = tt_capture(t, &c)
	_, ok := tester_style(w, find_text("drawn"))
	context.logger = tt_release(t, &c)
	testing.expect(t, !ok)
	testing.expectf(t, len(c.errors) == 1 && strings.contains(c.errors[0], "has no style here"), "%v", c.errors)
}

Tt_Retire :: struct {
	label:  Label_Handle,
	pops:   int,
	closed: int,
}

tt_retire_page :: proc(r: ^Tt_Retire) -> Page {
	return {title = "Home", user = r, build = proc(user: rawptr, _: Page_Handle) -> View {
		return view(button_create({title = "Open", user = user, on_click = proc(user: rawptr) {
			push({title = "Detail", user = user, on_pop = proc(user: rawptr) { (^Tt_Retire)(user).pops += 1 },
				build = proc(user: rawptr, _: Page_Handle) -> View {
					r := (^Tt_Retire)(user)
					r.label = label_create({text = "Detail body"})
					return view(r.label)
				}})
		}}))
	}}
}

@(test)
test_tester_retire_later :: proc(t: ^testing.T) {
	r: Tt_Retire
	w := tester_begin(t, {retire = .Later, retire_ms = 250})
	defer tester_end(w)
	tester_run(w, tt_retire_page(&r))
	tester_tap(w, find_text("Open"))
	views := len(g_headless.views)
	tester_back(w)
	// Popped and detached, but its widgets live on until the slide is over.
	testing.expect_value(t, r.pops, 1)
	expect_finds_nothing(w, find_text("Detail body"))
	testing.expect(t, state(r.label) != nil)
	testing.expect_value(t, len(g_headless.views), views)
	tester_pump(w, 249)
	testing.expect(t, state(r.label) != nil)
	tester_pump(w, 1)
	testing.expect(t, state(r.label) == nil)
	testing.expect(t, len(g_headless.views) < views)

	// A closed dialog's too; a page still waiting at the end goes with tester_end.
	d := dialog_show({title = "Note", user = &r, on_close = proc(user: rawptr) { (^Tt_Retire)(user).closed += 1 }})
	tester_pump(w)
	dialog_close(d)
	testing.expect_value(t, r.closed, 1)
	testing.expect(t, state(d) == nil, "the dialog's handle goes with on_close")
	views = len(g_headless.views)
	tester_pump(w)
	testing.expect_value(t, len(g_headless.views), views)
	tester_pump(w, 250)
	testing.expect(t, len(g_headless.views) < views)
	tester_tap(w, find_text("Open"))
	tester_back(w)
}

@(test)
test_tester_retire_next_pump :: proc(t: ^testing.T) {
	r: Tt_Retire
	w := tester_begin(t, {retire = .Later})
	defer tester_end(w)
	tester_run(w, tt_retire_page(&r))
	tester_tap(w, find_text("Open"))
	tester_back(w)
	testing.expect(t, state(r.label) != nil)
	tester_pump(w)
	testing.expect(t, state(r.label) == nil)
}
