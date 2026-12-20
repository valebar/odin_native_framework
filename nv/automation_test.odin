#+build-project-name nv
#+build !js
package nv

import "base:runtime"
import "core:math"
import "core:testing"

// The fixture's window: a canvas at (10, 20) of 200 × 100 and a button over its right half's
// bottom, hit tests answered from those rects.
Auto_Fixture :: struct {
	canvas:  ^Canvas_State,
	button:  ^Button_State,
	label:   ^Label_State,
	clicks:  int,
	events:  [dynamic][3]f64, // kind, x, y
	barrier: bool,
}

@(private = "file") g_fix: ^Auto_Fixture

auto_fixture_page :: proc(user: rawptr, _: Page_Handle) -> View {
	f := (^Auto_Fixture)(user)
	f.canvas = state(canvas_create({
		on_draw = proc(user: rawptr, p: ^Painter, width, height: f64) {
			f := (^Auto_Fixture)(user)
			draw_text(p, "plain", 5, 6)
			clip_push(p, 0, 0, 50, 50)
			draw_text(p, "cut", 40, 0) // 24 wide: cut to 10
			draw_text(p, "gone", 60, 0)
			clip_pop(p)
			transform_push(p, 100, 50, math.PI / 2) // a quarter turn about (100, 50)
			auto_region(p, .Control, 100, 50, 20, 10, tooltip = "Turned")
			transform_pop(p)
			auto_region(p, .Region, 0, 0, 60, 40, type = "Card", key = "card", link = "https://example.com/card")
			if f.barrier do auto_region(p, .Barrier, 0, 0, 200, 100)
		},
		on_pointer = proc(user: rawptr, kind: Pointer, x, y: f64) {
			f := (^Auto_Fixture)(user)
			append(&f.events, [3]f64{f64(kind), x, y})
		},
		user = f,
	}))
	f.button = state(button_create({title = "OK", on_click = proc(user: rawptr) { (^Auto_Fixture)(user).clicks += 1 }, user = f}))
	f.label = state(label_create({text = "Title"}))
	col := column_create({{view = f.label.root}, {view = f.canvas.root, flex = 1}, {view = f.button.root}})
	view_set_auto(col, "Page")
	return view(col)
}

auto_mock_rect :: proc(v: View) -> ([4]f64, bool) {
	if v == g_fix.canvas.root do return {10, 20, 200, 100}, true
	if v == g_fix.button.root do return {110, 90, 100, 30}, true
	if v == g_fix.label.root do return {10, 0, 50, 20}, true
	return {0, 0, 300, 200}, true // the column
}

auto_mock_backend :: Auto_Backend{
	window = proc() -> [4]f64 { return {0, 0, 300, 200} },
	rect   = auto_mock_rect,
	hit    = proc(x, y: f64, click: bool) -> View {
		for v in ([]View{g_fix.button.root, g_fix.canvas.root, g_fix.label.root}) {
			r, _ := auto_mock_rect(v)
			if auto_inside(x, y, r) && !(click && v == g_fix.label.root) do return v // the label passes clicks on, as on Windows
		}
		return nil
	},
	within = proc(inner, outer: View) -> bool {
		return mock_view_of(outer).kind == "flex" && inner != outer
	},
	parent     = proc(v: View) -> View { return nil },
	chrome     = proc(out: ^[dynamic]Auto_Element, allocator: runtime.Allocator) {},
	chrome_tap = proc(v: View) -> bool { return false },
	focused    = proc() -> View { return nil },
	png        = proc(scale: f64, allocator: runtime.Allocator) -> ([]u8, int, int, bool) { return nil, 0, 0, false },
}

auto_find :: proc(els: []Auto_Element, text: string) -> ^Auto_Element {
	for &e in els do if e.text == text || e.tooltip == text || e.type == text do return &e
	return nil
}

// After mock_begin: the fixture's backend, automation on.
auto_test_begin :: proc(f: ^Auto_Fixture) {
	g_fix = f
	g_auto_backend = auto_mock_backend
	automation_enable()
}

auto_test_end :: proc(f: ^Auto_Fixture) {
	delete(f.events)
	g_auto_backend = AUTO_BACKEND
	g_fix = nil
}

@(test)
test_automation_snapshot :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Auto_Fixture
	defer auto_test_end(&f)
	auto_test_begin(&f)
	run({title = "A", build = auto_fixture_page, user = &f})
	canvas_draw_notify(f.canvas, nil, 200, 100)

	els := automation_snapshot(context.temp_allocator)
	plain := auto_find(els, "plain")
	testing.expect(t, plain != nil && plain.kind == .Text)
	if plain != nil do testing.expect_value(t, plain.rect, [4]f64{15, 26, 40, 15}) // 5 chars × 8, size 15, at the canvas's (10, 20)
	cut := auto_find(els, "cut")
	if testing.expect(t, cut != nil) do testing.expect_value(t, cut.rect, [4]f64{50, 20, 10, 15})
	testing.expect(t, auto_find(els, "gone") == nil) // clipped out
	turned := auto_find(els, "Turned")
	if testing.expect(t, turned != nil) {
		r := turned.rect // (100..120, 50..60) a quarter turn about its top-left corner: x 90..100, y 50..70
		testing.expect(t, math.abs(r[0] - 100) < 1e-6 && math.abs(r[1] - 70) < 1e-6 && math.abs(r[2] - 10) < 1e-6 && math.abs(r[3] - 20) < 1e-6)
	}
	card := auto_find(els, "Card")
	page := auto_find(els, "Page")
	button := auto_find(els, "OK")
	title := auto_find(els, "Title")
	if testing.expect(t, card != nil && page != nil && button != nil && title != nil) {
		testing.expect_value(t, card.key, "card")
		testing.expect(t, automation_contains(card, plain))
		testing.expect(t, !automation_contains(card, turned))
		testing.expect(t, automation_contains(page, button))
		testing.expect(t, plain.hit && button.hit && title.hit)
		testing.expect_value(t, button.kind, Auto_Kind.Button)
	}

	// A barrier hides what its canvas drew before it.
	f.barrier = true
	canvas_draw_notify(f.canvas, nil, 200, 100)
	els = automation_snapshot(context.temp_allocator)
	if p := auto_find(els, "plain"); testing.expect(t, p != nil) do testing.expect(t, !p.hit)
}

// What the web's semantics mirror reads from a draw's record: a text's style and its box before
// the clip, an area's link.
@(test)
test_automation_record_mirror :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Auto_Fixture
	defer auto_test_end(&f)
	auto_test_begin(&f)
	run({title = "A", build = auto_fixture_page, user = &f})
	canvas_draw_notify(f.canvas, nil, 200, 100)

	c := f.canvas.auto
	cut, card := false, false
	for it in c.items {
		if it.kind == .Text && auto_str(c, it.strs[3], context.temp_allocator) == "cut" {
			cut = true
			testing.expect_value(t, it.rect, [4]f64{40, 0, 10, 15})
			testing.expect_value(t, it.whole, [4]f64{40, 0, 24, 15})
			testing.expect_value(t, it.style.size, 15)
		}
		if it.kind == .Region {
			card = true
			testing.expect_value(t, auto_str(c, it.strs[4], context.temp_allocator), "https://example.com/card")
		}
	}
	testing.expect(t, cut && card)
}

@(test)
test_automation_tap :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Auto_Fixture
	defer auto_test_end(&f)
	auto_test_begin(&f)
	run({title = "A", build = auto_fixture_page, user = &f})

	testing.expect(t, automation_tap(30, 40))
	testing.expect_value(t, len(f.events), 2)
	if len(f.events) == 2 {
		testing.expect_value(t, f.events[0], [3]f64{f64(Pointer.Down), 20, 20})
		testing.expect_value(t, f.events[1], [3]f64{f64(Pointer.Up), 20, 20})
	}
	testing.expect(t, automation_tap(150, 100))
	testing.expect_value(t, f.clicks, 1)
	testing.expect(t, !automation_tap(5, 190)) // nothing there
	testing.expect(t, !automation_tap(20, 10)) // a label takes no tap
}

// Widgets leave the registry with their page.
@(test)
test_automation_registry :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Auto_Fixture
	defer auto_test_end(&f)
	auto_test_begin(&f)
	run({title = "Root", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "R"})) }})
	push({title = "A", build = auto_fixture_page, user = &f})
	canvas_draw_notify(f.canvas, nil, 200, 100)
	testing.expect_value(t, len(g_auto.widgets), 4) // the root's label too
	testing.expect_value(t, len(g_auto.tags), 1)
	pop()
	mock_retire_parked()
	testing.expect_value(t, len(g_auto.widgets), 1)
	testing.expect_value(t, len(g_auto.tags), 0)
}

// A second view_set_auto for a view replaces its tag (a tooltip only when given), from any page.
@(test)
test_automation_tag_replaced :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Auto_Fixture
	defer auto_test_end(&f)
	auto_test_begin(&f)
	g_auto_backend.rect = proc(v: View) -> ([4]f64, bool) { return {0, 0, 100, 20}, true } // no fixture page
	g_auto_backend.hit = proc(x, y: f64, click: bool) -> View { return nil }
	@(static) kept: Label_Handle
	run({title = "Root", build = proc(_: rawptr, _: Page_Handle) -> View {
		kept = label_create({text = "pill"})
		view_set_auto(kept, "", key = "k", tooltip = "Old")
		return view(kept)
	}})
	push({title = "A", build = proc(_: rawptr, _: Page_Handle) -> View { return view(label_create({text = "a"})) }})
	view_set_auto(kept, "Pill", tooltip = "New") // while A is the current scope
	view_set_auto(kept, "Pill", key = "k2")
	testing.expect_value(t, len(g_auto.tags), 1)
	pop()
	mock_retire_parked()
	els := automation_snapshot(context.temp_allocator)
	testing.expect(t, auto_find(els, "Old") == nil)
	e := auto_find(els, "New")
	if testing.expect(t, e != nil) {
		testing.expect_value(t, e.type, "Pill")
		testing.expect_value(t, e.key, "k2")
	}
}
