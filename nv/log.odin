package nv

// Console logging through core:log, with a compact header:
// "HH:MM:SS.mmm L [thread] file.odin:line proc: text". `run` installs `logger()` when the app left
// the runtime's default (which drops everything); an app that wants a tag or an error hook sets
// `context.logger = nv.logger(..)` itself before `run`. `log.nil_logger()` is that same default,
// so it doesn't silence nv: raise `lowest_level` (e.g. `.Fatal`) instead. Threads that start from a fresh context
// copy the logger and name themselves with `log_thread_name`. Sinks: stdout below warnings and
// stderr from them (colours on a terminal) on the desktops and iOS, logcat at the level's priority
// on Android (no time: logcat has it), the browser console on the web.

import "base:runtime"
import "core:fmt"
import "core:log"
import "core:strings"

// -define:NV_LOG_LEVEL=debug|info|warn|error; else debug in debug builds, warnings and up in
// optimized ones.
LOG_LEVEL :: #config(NV_LOG_LEVEL, "")

// Called for every Error and above, on the logging thread; `origin` is the header without the time
// ("E [thread] file.odin:line proc"). An error logged from inside it is not passed on again.
Log_Error_Proc :: #type proc(text, origin: string)

// nv's logger. `tag` is logcat's (at most 31 bytes; elsewhere unused).
logger :: proc(tag := "nv", on_error: Log_Error_Proc = nil) -> log.Logger {
	n := copy(g_log_cfg.tag[:len(g_log_cfg.tag) - 1], tag)
	g_log_cfg.tag[n] = 0
	g_log_cfg.on_error = on_error
	log_platform_init()
	return {log_proc, nil, log_lowest(), {}}
}

// The lowest level `logger` lets through: NV_LOG_LEVEL, else by the build's optimization.
log_lowest :: proc() -> log.Level {
	switch LOG_LEVEL {
	case "debug": return .Debug
	case "info":  return .Info
	case "warn":  return .Warning
	case "error": return .Error
	}
	return .Debug when ODIN_OPTIMIZATION_MODE == .None else .Warning
}

// The calling thread's name in the header ("" = none); a literal or a string that outlives the thread.
log_thread_name :: proc(name: string) {
	g_log_thread = name
}

@(private)
g_log_cfg: struct {
	tag:      [32]u8, // NUL-terminated
	on_error: Log_Error_Proc,
}

@(private, thread_local)
g_log_thread: string

// Set while this thread runs the error hook.
@(private, thread_local)
g_log_in_hook: bool

// The error hook for a logged error, unless this thread is already inside it.
@(private)
log_dispatch_error :: proc(text: string, level: log.Level, loc: runtime.Source_Code_Location) {
	if level < .Error || g_log_cfg.on_error == nil || g_log_in_hook do return
	g_log_in_hook = true
	defer g_log_in_hook = false
	buf: [512]u8
	b := strings.builder_from_bytes(buf[:])
	g_log_cfg.on_error(text, strings.trim_right(log_format_header(&b, level, -1, g_log_thread, loc), ": "))
}

@(private)
log_level_letter :: proc(level: log.Level) -> string {
	switch {
	case level >= .Fatal:   return "F"
	case level >= .Error:   return "E"
	case level >= .Warning: return "W"
	case level >= .Info:    return "I"
	}
	return "D"
}

// ANSI colours of the header's parts and of the text, by level.
@(private) LOG_RESET  :: "\x1b[0m"
@(private) LOG_DIM    :: "\x1b[90m"
@(private) LOG_THREAD :: "\x1b[36m"
@(private) LOG_WHERE  :: "\x1b[34m"

@(private)
log_level_color :: proc(level: log.Level) -> (letter, text: string) {
	switch {
	case level >= .Error:   return "\x1b[1;31m", "\x1b[31m"
	case level >= .Warning: return "\x1b[1;33m", "\x1b[33m"
	case level >= .Info:    return "\x1b[1;32m", ""
	}
	return LOG_DIM, LOG_DIM
}

// A procedure's name as the header shows it: an anonymous one's generated name
// ("main::run_later$anon-main:app.odin:3776") as its enclosing one's ("run_later$anon").
@(private)
log_proc_name :: proc(name: string) -> string {
	name := name
	if i := strings.index(name, "$anon"); i >= 0 do name = name[:i + len("$anon")]
	if i := strings.last_index(name, "::"); i >= 0 do name = name[i + 2:]
	return name
}

// The header before the text, coloured with `color` (the text's colour left set). local_ms < 0
// leaves the time out. A fixed builder drops what doesn't fit.
@(private)
log_format_header :: proc(b: ^strings.Builder, level: log.Level, local_ms: i64, thread: string, loc: runtime.Source_Code_Location, color := false) -> string {
	paint :: proc(b: ^strings.Builder, color: bool, code: string) {
		if color do strings.write_string(b, code != "" ? code : LOG_RESET)
	}
	letter_color, text_color := log_level_color(level)
	if local_ms >= 0 {
		d := local_ms % 86_400_000
		paint(b, color, LOG_DIM)
		fmt.sbprintf(b, "%02d:%02d:%02d.%03d ", d / 3_600_000, d / 60_000 % 60, d / 1000 % 60, d % 1000)
	}
	paint(b, color, letter_color)
	strings.write_string(b, log_level_letter(level))
	paint(b, color, LOG_RESET)
	strings.write_byte(b, ' ')
	if thread != "" {
		paint(b, color, LOG_THREAD)
		fmt.sbprintf(b, "[%s] ", thread)
	}
	file := loc.file_path
	if i := strings.last_index_any(file, "/\\"); i >= 0 do file = file[i + 1:]
	paint(b, color, LOG_WHERE)
	fmt.sbprintf(b, "%s:%d", file, loc.line)
	paint(b, color, LOG_DIM)
	fmt.sbprintf(b, " %s:", log_proc_name(loc.procedure))
	paint(b, color, text_color)
	strings.write_byte(b, ' ')
	return strings.to_string(b^)
}
