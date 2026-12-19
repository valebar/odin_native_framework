#+build-project-name nv
#+build !js
package nv

// The core's widgets, bitmaps, fonts and theme against the mock backend (mock_test.odin), and its
// pure helpers. Fixture tests start with mock_begin(t) and end with mock_end(t), as in nav_test.

import "core:testing"

// TrueType, family Tuffy, OS/2 weight 700, not italic.
TUFFY_BOLD :: #load("../app/assets/tuffy_bold.ttf")

@(test)
test_text_is_copied :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	buf := [5]u8{'h', 'e', 'l', 'l', 'o'}
	callback_enter()
	l := label_create({text = string(buf[:])})
	b := button_create({title = string(buf[:])})
	buf[0] = 'j'
	testing.expect_value(t, state(l).label.text, "hello")
	testing.expect_value(t, state(b).button.title, "hello")
	label_set_text(l, string(buf[:]))
	button_set_title(b, string(buf[:]))
	buf[0] = 'y'
	testing.expect_value(t, state(l).label.text, "jello")
	testing.expect_value(t, state(b).button.title, "jello")
	callback_exit()
	expect_log(t, "label_init hello", "button_init hello", "label_set_text jello", "button_set_title jello")
}

// Win32, GTK and Android report a programmatic set as a change (the mock does too); the core keeps
// it from the app.
@(test)
test_input_set_text_is_silent :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	on_change :: proc(_: rawptr, text: string) {
		mock_log("on_change %s", text)
	}
	on_submit :: proc(_: rawptr, text: string) {
		mock_log("on_submit %s", text)
	}
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	f := input_create({text = "a", on_change = on_change, on_submit = on_submit})
	input_set_text(f, "abc")
	callback_exit()
	mock_type(state(f), "abcd")
	mock_type(state(f), "abcd", submit = true)
	text := input_text(f)
	testing.expect_value(t, text, "abcd")
	delete(text)
	expect_log(t, "input_init a", "input_set_text abc", "on_change abcd", "on_submit abcd")
}

@(test)
test_bitmap_reference_counts :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	testing.expect(t, bitmap_from_bytes(nil) == nil)
	expect_log(t) // nothing to decode: the backend is never asked
	mock.decode_ok = false
	testing.expect(t, bitmap_from_bytes({40, 20}) == nil) // refused: the Bitmap must not leak
	expect_log(t, "bitmap_decode refused")
	mock.decode_ok = true

	callback_enter()
	bm := bitmap_from_bytes({40, 20})
	img := image_create({bitmap = bm})
	testing.expect_value(t, bm.refs, 2)
	bitmap_free(bm) // the app's reference; the image keeps the bitmap
	testing.expect_value(t, bm.refs, 1)
	testing.expect_value(t, image_natural_size(state(img)), [2]f64{40, 20})
	image_set_bitmap(img, nil)
	callback_exit()
	expect_log(t, "bitmap_decode 40x20", "image_init", "image_set_bitmap false", "bitmap_free 40x20")
}

// max_px: a larger image is kept scaled down to it, aspect kept; a smaller one as it is.
@(test)
test_bitmap_max_px :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	big := bitmap_from_bytes({40, 20}, max_px = 10)
	testing.expect_value(t, big.width, 10)
	testing.expect_value(t, big.height, 5)
	sw, sh := bitmap_size(big)
	testing.expect(t, sw == 40 && sh == 20, "layout keeps the image's own size")
	small := bitmap_from_bytes({8, 4}, max_px = 10)
	testing.expect_value(t, small.width, 8)
	bitmap_free(big)
	bitmap_free(small)
	expect_log(t, "bitmap_decode 40x20", "bitmap_scale 40x20 to 10x5", "bitmap_decode 8x4", "bitmap_free 10x5", "bitmap_free 8x4")
	w, h, smaller := bitmap_fit(1, 3000, 1000)
	testing.expect(t, smaller && w == 1 && h == 1000, "a side never rounds to 0")
}

@(test)
test_font_reference_counts :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root, b := Mock_Page{name = "Root"}, Mock_Page{name = "B"}
	mock_launch(&root)
	testing.expect(t, font_from_bytes({1, 2, 3}) == nil)
	expect_log(t) // not a font: the backend is never asked
	mock.font_ok = false
	testing.expect(t, font_from_bytes(TUFFY_BOLD) == nil) // refused: the family string must not leak
	expect_log(t, "font_load Tuffy")
	mock.font_ok = true

	callback_enter()
	f := font_from_bytes(TUFFY_BOLD)
	testing.expect(t, f != nil && f.family == "Tuffy" && f.weight == 700 && !f.italic && f.refs == 1)
	push(mock_page(&b))
	l := label_create({text = "x", style = {font = f}})
	testing.expect(t, state(l).label.style.font == f && f.refs == 2)
	font_free(f) // the app's reference; the label keeps the font
	testing.expect_value(t, f.refs, 1)
	pop()
	callback_exit() // B's scope dies: the label drops the last reference
	expect_log(t, "font_load Tuffy", "build B", "label_init B", "nav_push B", "label_init x", "nav_pop B -> Root",
		"nav_release B", "on_pop B", "release label x", "font_free Tuffy", "release label B")
}

// http_get answers with the status and the body of any status; an image is decoded from a 2xx
// answer only.
@(test)
test_http_get_status :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	Got :: struct { status, body, calls: int, no_image: bool }
	got: Got
	callback_enter()
	http_get({url = "a", user_agent = "ua", timeout_ms = 30_000, user = &got, on_done = proc(user: rawptr, status: int, data: []u8) {
		g := (^Got)(user)
		g.status, g.body = status, len(data)
		g.calls += 1
	}})
	bitmap_fetch("b", proc(user: rawptr, b: ^Bitmap) { (^Got)(user).no_image = b == nil }, &got)
	testing.expect_value(t, mock.fetches[0].user_agent, "ua")
	testing.expect_value(t, mock.fetches[0].timeout_ms, 30_000)
	callback_exit()
	mock_fetch_finish(0, transmute([]u8)string("gone"), 404)
	testing.expect(t, got.status == 404 && got.body == 4 && got.calls == 1)
	mock_fetch_finish(1, {8, 8}, 503) // no decode
	testing.expect(t, got.no_image)
	expect_log(t, "fetch_start a", "fetch_start b")
}

// http_request hands the backend its method, headers and body (copied); http_get is a GET without them.
@(test)
test_http_request_fields :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	status := 0
	callback_enter()
	body := []u8{'{', '}'}
	http_request({method = "PUT", url = "https://h/x", body = body, user = &status,
		headers = {{"Accept", "application/json"}, {"Authorization", "Bearer t"}},
		on_done = proc(user: rawptr, s: int, data: []u8) { (^int)(user)^ = s }})
	body[0] = 'x' // the request kept its own copy
	http_get({url = "g"})
	f := mock.fetches[0]
	testing.expect_value(t, f.method, "PUT")
	testing.expect_value(t, f.headers, "Accept: application/json\nAuthorization: Bearer t\n")
	testing.expect_value(t, string(f.body), "{}")
	testing.expect_value(t, mock.fetches[1].method, "GET")
	testing.expect_value(t, mock.fetches[1].headers, "")
	testing.expect(t, mock.fetches[1].body == nil)
	callback_exit()
	mock_fetch_finish(0, nil, 204)
	testing.expect_value(t, status, 204)
	mock_fetch_finish(1, nil)
	expect_log(t, "fetch_start https://h/x", "fetch_start g")
}

@(test)
test_http_header_lines :: proc(t: ^testing.T) {
	text := http_headers_text({{"A", "1"}, {"B-C", "x: y"}}, context.allocator)
	defer delete(text)
	rest := text
	name, value, ok := http_header_next(&rest)
	testing.expect(t, ok && name == "A" && value == "1")
	name, value, ok = http_header_next(&rest)
	testing.expect(t, ok && name == "B-C" && value == "x: y")
	_, _, ok = http_header_next(&rest)
	testing.expect(t, !ok)
}

@(test)
test_url_split :: proc(t: ^testing.T) {
	Case :: struct { url: string, secure: bool, host: string, port: u16, object: string, ok: bool }
	for c in ([]Case{
		{"https://staging.deska.si/api/v1/users/7?x=1", true, "staging.deska.si", 443, "/api/v1/users/7?x=1", true},
		{"http://h:8080", false, "h", 8080, "/", true},
		{"https://h?q", true, "h", 443, "/?q", true},
		{"https://h/p#frag", true, "h", 443, "/p", true},
		{"ftp://h/p", false, "", 0, "", false},
		{"https://h:99999/", true, "h", 443, "", false},
	}) {
		secure, host, port, object, ok := url_split(c.url)
		testing.expectf(t, ok == c.ok, "%s: ok %v", c.url, ok)
		if !c.ok do continue
		testing.expectf(t, secure == c.secure && host == c.host && port == c.port && object == c.object,
			"%s: %v %s %d %s", c.url, secure, host, port, object)
	}
	free_all(context.temp_allocator)
}

// A download that lost the race to image_set_bitmap is dropped, and so is one that lands after its
// image's page is gone.
@(test)
test_image_drops_stale_downloads :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root, b := Mock_Page{name = "Root"}, Mock_Page{name = "B"}
	mock_launch(&root)
	callback_enter()
	img := image_create({url = "u"})
	b2 := bitmap_from_bytes({2, 2})
	image_set_bitmap(img, b2)
	bitmap_free(b2)
	callback_exit()
	mock_fetch_finish(0, {8, 8})
	testing.expect(t, state(img).bitmap == b2 && state(img).fetch == nil)

	callback_enter()
	push(mock_page(&b))
	image_create({url = "v"})
	pop()
	callback_exit()
	mock_fetch_finish(1, {4, 4})
	expect_log(t, "image_init", "fetch_start u", "bitmap_decode 2x2", "image_set_bitmap true", "bitmap_decode 8x8", "bitmap_free 8x8",
		"build B", "label_init B", "nav_push B", "image_init", "fetch_start v", "nav_pop B -> Root", "nav_release B", "on_pop B",
		"release image", "release label B", "bitmap_decode 4x4", "bitmap_free 4x4")
}

@(test)
test_theme_change_only_on_flip :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	on_change :: proc(_: rawptr) {
		mock_log("on_change")
	}
	theme_set({mode = .System, on_change = on_change})
	testing.expect(t, !theme_dark())
	root := Mock_Page{name = "Root"}
	mock_launch(&root)

	mock.system_dark = true
	theme_notify()
	expect_log(t, "theme_recolor true", "on_change")
	theme_notify()
	expect_log(t)
	theme_set_mode(.Dark) // already dark: the platform is told, the app is not
	expect_log(t, "theme_apply_mode Dark")
	theme_set_mode(.Light)
	expect_log(t, "theme_apply_mode Light", "theme_recolor false", "on_change")
	testing.expect(t, theme_palette().background == PALETTE_LIGHT.background)
	mock.system_accent = {1, 0, 0, 1}
	testing.expect(t, theme_palette().accent == Color{1, 0, 0, 1})
}

@(test)
test_text_style_merge :: proc(t: ^testing.T) {
	f := Font{family = "F"}
	base := Text_Style{size = 15, weight = .Bold, color = {1, 0, 0, 1}, font = &f}
	testing.expect(t, text_style_merge({}, base) == base)
	m := text_style_merge({size = 20, weight = .Medium, italic = true, color = {0, 1, 0, 1}}, base)
	testing.expect(t, m.size == 20 && m.weight == .Medium && m.italic && m.color == Color{0, 1, 0, 1} && m.font == &f)
	testing.expect(t, text_style_merge({}, {italic = true}).italic)
	testing.expect(t, text_style_merge({color = {1, 1, 1, 0}}, base).color == base.color) // alpha 0 is unset
}

@(test)
test_text_weight :: proc(t: ^testing.T) {
	testing.expect_value(t, text_weight(.Default, true), Weight.Bold)
	testing.expect_value(t, text_weight(.Default, false), Weight.Regular)
	testing.expect_value(t, text_weight(.Medium, true), Weight.Medium)
}

@(test)
test_image_fit_rect :: proc(t: ^testing.T) {
	b := Bitmap{width = 200, height = 100}
	testing.expect_value(t, image_fit_rect(.Fill, &b, 100, 100), [4]f64{0, 0, 100, 100})
	testing.expect_value(t, image_fit_rect(.Contain, &b, 100, 100), [4]f64{0, 25, 100, 50})
	testing.expect_value(t, image_fit_rect(.Cover, &b, 100, 100), [4]f64{-50, 0, 200, 100})
	empty := Bitmap{}
	testing.expect_value(t, image_fit_rect(.Contain, &empty, 30, 40), [4]f64{0, 0, 30, 40})
}

@(test)
test_image_natural_size :: proc(t: ^testing.T) {
	h := Image_State{image = {width = 30, height = 10}}
	testing.expect_value(t, image_natural_size(&h), [2]f64{30, 10}) // no bitmap: as given
	b := Bitmap{width = 40, height = 20}
	h.bitmap = &b
	h.image = {width = 10}
	testing.expect_value(t, image_natural_size(&h), [2]f64{10, 5})
	h.image = {height = 10}
	testing.expect_value(t, image_natural_size(&h), [2]f64{20, 10})
	h.image = {}
	testing.expect_value(t, image_natural_size(&h), [2]f64{40, 20})
	h.image = {width = 7, height = 9}
	testing.expect_value(t, image_natural_size(&h), [2]f64{7, 9})
}

@(test)
test_container_frame :: proc(t: ^testing.T) {
	h := Container_State{container = {margin = {1, 2, 3, 4}, border_width = 5, padding = {10, 20, 30, 40}}}
	testing.expect_value(t, container_frame(&h), Insets{16, 27, 38, 49})
}

// A progress is a canvas inside a fixed-size container; both belong to the page's scope.
@(test)
test_progress_create :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	p := progress_create({value = 0.3})
	testing.expect_value(t, state(p).progress.stroke, 4)
	testing.expect_value(t, state(p).progress.size, 36)
	testing.expect_value(t, state(p).container.container.width, 36)
	testing.expect_value(t, state(p).container.container.child, state(p).canvas.root)
	testing.expect_value(t, view(p), state(p).container.root)
	progress_set_value(p, nil)
	callback_exit()
	expect_log(t, "canvas_init", "container_init", "canvas_redraw")
}

// A light / dark flip repaints every live progress (the default color is the palette's accent).
@(test)
test_progress_follows_theme :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	theme_set({mode = .System})
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	a := progress_create({})
	b := progress_create({value = 0.5})
	callback_exit()
	testing.expect(t, g_progress == state(b) && state(b).next == state(a) && state(a).prev == state(b))
	expect_log(t, "canvas_init", "container_init", "canvas_init", "container_init")
	mock.system_dark = true
	theme_notify()
	expect_log(t, "theme_recolor true", "canvas_redraw", "canvas_redraw")
}

@(test)
test_fast_out_slow_in :: proc(t: ^testing.T) {
	testing.expect(t, abs(fast_out_slow_in(0)) < 1e-6)
	testing.expect(t, abs(fast_out_slow_in(1) - 1) < 1e-6)
	prev := 0.0
	for i in 1..=100 {
		y := fast_out_slow_in(f64(i) / 100)
		testing.expect(t, y >= prev)
		prev = y
	}
	testing.expect(t, fast_out_slow_in(0.5) > 0.5) // fast out
}

// The indeterminate arc never vanishes, peaks near 270° mid-cycle and its start is continuous
// across a cycle boundary (mod 360).
@(test)
test_progress_arc :: proc(t: ^testing.T) {
	peak := 0.0
	for ms := 0.0; ms < 5000; ms += 7 {
		_, sweep := progress_arc(ms)
		testing.expect(t, sweep > 0 && sweep <= 270)
		peak = max(peak, sweep)
	}
	testing.expect(t, peak > 260)
	a, _ := progress_arc(1333 - 0.01)
	b, _ := progress_arc(1333)
	d := a - b
	d -= 360 * f64(i64(d / 360 + (d >= 0 ? 0.5 : -0.5)))
	testing.expect(t, abs(d) < 0.5)
}

@(test)
test_color_argb :: proc(t: ^testing.T) {
	testing.expect_value(t, color_argb({1, 0, 0, 1}), 0xFFFF0000)
	testing.expect_value(t, color_argb({}), 0)
	testing.expect_value(t, color_argb({2, -1, 0.5, 1}), 0xFFFF0080) // clamped; 0.5 rounds to 0x80
}

@(test)
test_opentype_info :: proc(t: ^testing.T) {
	data := TUFFY_BOLD
	family, weight, italic, ok := opentype_info(data)
	defer delete(family)
	testing.expect(t, ok && family == "Tuffy" && weight == 700 && !italic)
	_, _, _, ok_nil := opentype_info(nil)
	_, _, _, ok_cut := opentype_info(data[:64]) // the table directory points past the end
	_, _, _, ok_woff := opentype_info(transmute([]u8)string("wOFF........"))
	testing.expect(t, !ok_nil && !ok_cut && !ok_woff)
}

@(test)
test_app_id_and_window_mode :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	buf := [5]u8{'a', '.', 'b', '.', 'c'}
	set_app_id(string(buf[:]))
	buf[0] = 'x'
	testing.expect_value(t, g_app_id, "a.b.c")
	set_app_id("com.example.app") // the first one freed
	testing.expect_value(t, g_app_id, "com.example.app")
	window_set_mode(.Kiosk)
	testing.expect_value(t, g_window.mode, Window_Mode.Kiosk)
}

@(test)
test_input_keyboard_and_focus :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root, b := Mock_Page{name = "Root"}, Mock_Page{name = "B"}
	mock_launch(&root)
	callback_enter()
	push(mock_page(&b))
	pin := input_create({text = "12", keyboard = .Number, secure = true})
	plain := input_create({text = "a"})
	input_focus(pin, select_all = true)
	input_focus(plain)
	input_unfocus(plain)
	pop()
	input_focus(pin) // its page is gone
	callback_exit()
	expect_log(t, "build B", "label_init B", "nav_push B", "input_init 12 Number secure", "input_init a", "input_focus 12 all", "input_focus a",
		"input_unfocus a", "nav_pop B -> Root", "nav_release B", "on_pop B", "release input a", "release input 12", "release label B")
}

// Pixels make a bitmap whose pixels can be replaced in place at the same size; a decoded one's can't.
@(test)
test_bitmap_from_rgba :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	px := [8]u8{7, 0, 0, 255, 0, 0, 0, 255}
	testing.expect(t, bitmap_from_rgba(0, 1, px[:]) == nil)
	testing.expect(t, bitmap_from_rgba(3, 1, px[:]) == nil) // too few bytes
	expect_log(t)
	mock.decode_ok = false
	testing.expect(t, bitmap_from_rgba(2, 1, px[:]) == nil) // refused: the Bitmap must not leak
	expect_log(t, "bitmap_rgba 2x1 7")
	mock.decode_ok = true

	callback_enter()
	b := bitmap_from_rgba(1, 1, px[:]) // more bytes than one pixel: the first four
	testing.expect(t, b != nil && b.rgba && b.width == 1 && b.height == 1 && b.refs == 1)
	img := image_create({bitmap = b})
	px[0] = 9
	testing.expect(t, bitmap_set_rgba(b, px[:4]))
	testing.expect(t, !bitmap_set_rgba(b, px[:])) // another size
	testing.expect(t, !bitmap_set_rgba(nil, px[:4]))
	image_set_bitmap(img, b)
	decoded := bitmap_from_bytes({1, 1})
	testing.expect(t, !bitmap_set_rgba(decoded, px[:4]))
	bitmap_free(decoded)
	bitmap_free(b) // the image keeps it
	callback_exit()
	expect_log(t, "bitmap_rgba 1x1 7", "image_init", "bitmap_set_rgba 1x1 9", "image_set_bitmap true", "bitmap_decode 1x1", "bitmap_free 1x1")
	testing.expect_value(t, b.refs, 1)
}

@(test)
test_asset_read :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.asset = {1, 2, 3}
	data, ok := asset_read("data/x.bin")
	defer delete(data)
	testing.expect(t, ok && len(data) == 3 && data[2] == 3)
	mock.asset = nil
	none, found := asset_read("missing")
	testing.expect(t, !found && none == nil)
	expect_log(t, "asset_read data/x.bin", "asset_read missing")
}

@(test)
test_lifecycle_handler_gets_states :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	defer g_lifecycle = {}
	lifecycle_notify(.Paused) // no handler yet: nothing
	@(static) got: [4]App_State
	@(static) n: int
	n = 0
	set_lifecycle_handler(proc(user: rawptr, state: App_State) { if n < len(got) { got[n] = state; n += 1 } }, nil)
	lifecycle_notify(.Inactive)
	lifecycle_notify(.Paused)
	lifecycle_notify(.Resumed)
	testing.expect_value(t, n, 3)
	testing.expect(t, got[0] == .Inactive && got[1] == .Paused && got[2] == .Resumed)
}

// A negative margin or padding counts as 0, side by side (Flutter asserts it); Dialog.padding too.
@(test)
test_container_negative_insets :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	h := container_create({margin = {-16, 4, -1, 0}, padding = {3, -2, 0, -8}})
	d := dialog_show({title = "D", padding = Insets{-4, 16, 0, 16}})
	callback_exit()
	testing.expect_value(t, state(h).container.margin, Insets{0, 4, 0, 0})
	testing.expect_value(t, state(h).container.padding, Insets{3, 0, 0, 0})
	testing.expect_value(t, mock_view_of(state(d).body).box.container.padding, Insets{0, 16, 0, 16})
	dialog_close(d)
}
