#+build-project-name nv
#+build !js
package nv

// callback_trace.odin: the callback a warning, an error or an assert happened in, and the app's
// file:line on nv's warnings about a call.

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:strings"
import "core:testing"

@(private = "file")
g_trace: struct {
	seen:      [512]u8, // what callback_context said in the last trace_note
	seen_len:  int,
	button:    Button_Handle,
	line:      int, // the button_create's
	push_line: int,
	dead:      Label_Handle,
	logged:    [256]u8,
	logged_len: int,
	logged_loc: runtime.Source_Code_Location,
	suffix_info, suffix_warn: [512]u8,
	info_len, warn_len: int,
	origin:    [512]u8,
	origin_len: int,
}

@(private = "file")
trace_note :: proc() {
	g_trace.seen_len = len(callback_context(g_trace.seen[:]))
}

@(private = "file")
trace_seen :: proc() -> string {
	return string(g_trace.seen[:g_trace.seen_len])
}

// A root page with one button whose on_click runs `on_click`.
@(private = "file")
trace_root :: proc(title: string, on_click: proc(user: rawptr)) -> Page {
	return {title = title, user = rawptr(on_click), build = proc(user: rawptr, _: Page_Handle) -> View {
		g_trace.button = button_create({title = "Save", on_click = (proc(user: rawptr))(user)})
		g_trace.line = int(#location().line) - 1
		return view(g_trace.button)
	}}
}

@(private = "file")
trace_click :: proc() {
	callback_enter()
	defer callback_exit()
	button_notify(state(g_trace.button))
}

@(test)
test_callback_context_names_the_widget :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_trace = {}
	run(trace_root("Root", proc(_: rawptr) { trace_note() }))
	buf: [64]u8
	testing.expect_value(t, callback_context(buf[:]), "")
	trace_click()
	testing.expect_value(t, trace_seen(), fmt.tprintf(`in button "Save" on_click (callback_trace_test.odin:%d, page "Root")`, g_trace.line))
	testing.expect_value(t, g_cb_depth, 0)
}

@(test)
test_callback_context_nests :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_trace = {}
	run(trace_root("Root", proc(_: rawptr) {
		push({title = "Detail", build = proc(_: rawptr, _: Page_Handle) -> View {
			trace_note()
			return view(container_create({}))
		}})
		g_trace.push_line = int(#location().line) - 4
	}))
	trace_click()
	testing.expect_value(t, trace_seen(), fmt.tprintf(`in page "Detail" build (callback_trace_test.odin:%d); from button "Save" on_click (callback_trace_test.odin:%d, page "Root")`,
		g_trace.push_line, g_trace.line))
}

// Warnings and up get the context; the error hook's origin too.
@(test)
test_callback_context_in_log :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_trace = {}
	saved := g_log_cfg
	defer g_log_cfg = saved
	g_log_cfg.on_error = proc(_, origin: string) { g_trace.origin_len = copy(g_trace.origin[:], origin) }
	run(trace_root("Root", proc(_: rawptr) {
		g_trace.info_len = len(log_callback_suffix(g_trace.suffix_info[:], .Info))
		g_trace.warn_len = len(log_callback_suffix(g_trace.suffix_warn[:], .Warning))
		log_dispatch_error("boom", .Error, {file_path = "/app/x.odin", line = 5, procedure = "p"})
	}))
	trace_click()
	want := fmt.tprintf(`in button "Save" on_click (callback_trace_test.odin:%d, page "Root")`, g_trace.line)
	testing.expect_value(t, g_trace.info_len, 0)
	testing.expect_value(t, string(g_trace.suffix_warn[:g_trace.warn_len]), fmt.tprintf(" (%s)", want))
	testing.expect_value(t, string(g_trace.origin[:g_trace.origin_len]), fmt.tprintf("E x.odin:5 p (%s)", want))
	buf: [64]u8
	testing.expect_value(t, log_callback_suffix(buf[:], .Error), "") // outside a callback
}

@(private = "file")
trace_capture :: proc(_: rawptr, _: log.Level, text: string, _: log.Options, location := #caller_location) {
	g_trace.logged_len = copy(g_trace.logged[:], text)
	g_trace.logged_loc = location
}

// A dead handle's warning has the app's file:line and names nv's proc.
@(test)
test_dead_handle_warning_location :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	g_trace = {}
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	callback_enter()
	push({title = "Detail", build = proc(_: rawptr, _: Page_Handle) -> View {
		g_trace.dead = label_create({text = "x"})
		return view(g_trace.dead)
	}})
	pop()
	callback_exit()
	line: int
	{
		context.logger = {trace_capture, nil, .Debug, {}}
		label_set_text(g_trace.dead, "y")
		line = int(#location().line) - 1
	}
	when ODIN_DEBUG {
		testing.expect_value(t, string(g_trace.logged[:g_trace.logged_len]), "nv.label_set_text got a handle whose page or dialog is gone")
		testing.expect(t, strings.has_suffix(g_trace.logged_loc.file_path, "callback_trace_test.odin"))
		testing.expect_value(t, int(g_trace.logged_loc.line), line)
	} else {
		testing.expect_value(t, g_trace.logged_len, 0) // only a debug build warns
	}
	mock_log_clear()
}

// Frames without a slot, a widget gone during its callback, and more frames than are kept.
@(test)
test_callback_frames_other :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	root := Mock_Page{name = "Root"}
	mock_launch(&root)
	buf: [512]u8
	{
		callback_in_other("action", "on_click", "Refresh")
		testing.expect_value(t, callback_context(buf[:]), `in action "Refresh" on_click`)
	}
	{
		callback_in(Slot_Id{0, 999}, "on_click")
		testing.expect_value(t, callback_context(buf[:]), "in on_click of a widget that is gone")
	}
	testing.expect_value(t, g_cb_depth, 0)

	tm := new(Timer, nv_heap())
	tm^ = {fn = proc(_: rawptr) { trace_note() }, ctx = context, noun = "post_main"}
	timer_fire(tm)
	testing.expect_value(t, trace_seen(), "in post_main callback")
	testing.expect_value(t, app_site(#location()), runtime.Source_Code_Location{}) // nv's own call
	testing.expect_value(t, app_site({file_path = "/app/a.odin", line = 3}).line, 3)

	deep :: proc(n: int) {
		callback_in_other("x", "e")
		if n > 1 do deep(n - 1)
		else do trace_note()
	}
	deep(CALLBACK_FRAMES + 4)
	s := trace_seen()
	testing.expect(t, strings.has_prefix(s, "in 4 more nested callbacks; from x e; from x e"), s)
	testing.expect_value(t, strings.count(s, "; from "), CALLBACK_FRAMES)
	testing.expect_value(t, g_cb_depth, 0)
}

@(test)
test_run_installs_assertion_proc :: proc(t: ^testing.T) {
	mock_begin(t)
	root := Mock_Page{name = "root"}
	{
		context.assertion_failure_proc = runtime.default_assertion_failure_proc
		mock_launch(&root)
	}
	testing.expect(t, g_main_ctx.assertion_failure_proc == log_assertion_failure)
	mock_end(t)

	mock_begin(t)
	own :: proc(_, _: string, _: runtime.Source_Code_Location) -> ! { runtime.trap() }
	{
		context.assertion_failure_proc = own
		mock_launch(&root)
	}
	testing.expect(t, g_main_ctx.assertion_failure_proc == own) // the app's own is kept
	mock_end(t)
}
