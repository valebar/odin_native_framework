#+build-project-name nv
#+build !js
package nv

import "base:runtime"
import "core:log"
import "core:strings"
import "core:testing"

@(test)
test_log_format_header :: proc(t: ^testing.T) {
	loc := runtime.Source_Code_Location{file_path = "/a/b/nv/nav.odin", line = 447, procedure = "nav_push"}
	b := strings.builder_make(context.temp_allocator)
	ms := i64(((10 * 60 + 15) * 60 + 3) * 1000 + 412) + 86_400_000 * 3
	testing.expect_value(t, log_format_header(&b, .Info, ms, "fetch", loc), "10:15:03.412 I [fetch] nav.odin:447 nav_push: ")
	strings.builder_reset(&b)
	loc.file_path = `C:\src\scope.odin`
	testing.expect_value(t, log_format_header(&b, .Warning, -1, "", loc), "W scope.odin:447 nav_push: ")
	strings.builder_reset(&b)
	h := log_format_header(&b, .Error, -1, "", loc, true)
	testing.expect(t, strings.has_prefix(h, "\x1b[1;31mE\x1b[0m "))
	testing.expect(t, strings.has_suffix(h, ":\x1b[31m "))
	testing.expect_value(t, log_proc_name("nv::run_later$anon-nv:app.odin:3776"), "run_later$anon")
	testing.expect_value(t, log_proc_name("nv::a$anon-nv:x.odin:1$anon-nv:x.odin:2"), "a$anon")
	testing.expect_value(t, log_proc_name("nav_push"), "nav_push")
	testing.expect_value(t, log_level_letter(.Debug), "D")
	testing.expect_value(t, log_level_letter(.Info), "I")
	testing.expect_value(t, log_level_letter(.Error), "E")
	testing.expect_value(t, log_level_letter(.Fatal), "F")
}

@(test)
test_log_header_fits_small_buffer :: proc(t: ^testing.T) {
	// A fixed builder drops what doesn't fit rather than overflowing.
	backing: [16]u8
	b := strings.builder_from_bytes(backing[:])
	loc := runtime.Source_Code_Location{file_path = "x.odin", line = 1, procedure = "a_very_long_procedure_name"}
	h := log_format_header(&b, .Info, 0, "main", loc)
	testing.expect(t, len(h) <= 16)
}

@(private = "file")
g_hook: struct {
	calls:        int,
	text, origin: string,
}

@(test)
test_log_error_hook :: proc(t: ^testing.T) {
	saved := g_log_cfg
	defer g_log_cfg = saved
	g_hook = {}
	g_log_cfg.on_error = proc(text, origin: string) {
		g_hook.calls += 1
		g_hook.text = strings.clone(text, context.temp_allocator)
		g_hook.origin = strings.clone(origin, context.temp_allocator)
		log_dispatch_error("again", .Error, {}) // an error logged from the hook is not passed on
	}
	loc := runtime.Source_Code_Location{file_path = "/nv/x.odin", line = 5, procedure = "p"}
	log_dispatch_error("below", .Warning, loc)
	testing.expect_value(t, g_hook.calls, 0)
	g_log_thread = "w"
	defer g_log_thread = ""
	log_dispatch_error("boom", .Error, loc)
	testing.expect_value(t, g_hook.calls, 1)
	testing.expect_value(t, g_hook.text, "boom")
	testing.expect_value(t, g_hook.origin, "E [w] x.odin:5 p")
	testing.expect(t, !g_log_in_hook)
	log_dispatch_error("fatal", .Fatal, loc)
	testing.expect_value(t, g_hook.calls, 2)
}

@(test)
test_log_tag_and_level :: proc(t: ^testing.T) {
	saved := g_log_cfg
	defer g_log_cfg = saved
	l := logger("a_tag_much_longer_than_the_thirty_one_bytes_logcat_keeps")
	testing.expect_value(t, string(cstring(&g_log_cfg.tag[0])), "a_tag_much_longer_than_the_thir")
	testing.expect_value(t, l.lowest_level, log_lowest())
	if LOG_LEVEL == "" && ODIN_OPTIMIZATION_MODE == .None do testing.expect_value(t, log_lowest(), log.Level.Debug)
}

@(test)
test_run_installs_logger :: proc(t: ^testing.T) {
	mock_begin(t)
	root := Mock_Page{name = "root"}
	{
		context.logger = runtime.default_logger()
		mock_launch(&root)
	}
	testing.expect(t, g_main_ctx.logger.procedure == log_proc)
	mock_end(t)

	mock_begin(t)
	mock_launch(&root) // the test runner's logger is the app's own: kept
	testing.expect(t, g_main_ctx.logger.procedure == context.logger.procedure)
	mock_end(t)
}
