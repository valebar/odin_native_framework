package nv

// Console logging through core:log, with a compact header:
// "HH:MM:SS.mmm L [thread] file.odin:line proc: text". `run` installs `logger()` when the app left
// the runtime's default (which drops everything); an app that wants a tag or an error hook sets
// `context.logger = nv.logger(..)` itself before `run`. `log.nil_logger()` is that same default,
// so it doesn't silence nv: raise `lowest_level` (e.g. `.Fatal`) instead. Threads that start from a fresh context
// copy the logger and name themselves with `log_thread_name`. Sinks: stdout below warnings and
// stderr from them (colours on a terminal) on the desktops and iOS, logcat at the level's priority
// on Android (no time: logcat has it), the browser console on the web.
//
// A warning or error logged while nv runs one of the app's callbacks ends with the callback, " (in
// button "Save" on_click (settings.odin:88, page "Settings"))", and so does the error hook's
// `origin`. nv's own warnings about a call (a dead handle) have the app's file:line. `run` also
// makes a failed assert or a panic a Fatal line with that context when the app kept the runtime's
// assertion_failure_proc; an app with its own can add `callback_context` to what it reports.

import "base:runtime"
import "core:strconv"
import "core:strings"

// -define:NV_LOG_LEVEL=debug|info|warn|error; else debug in debug builds, warnings and up in
// optimized ones.
LOG_LEVEL :: #config(NV_LOG_LEVEL, "")

// Called for every Error and above, on the logging thread; `origin` is the header without the time
// ("E [thread] file.odin:line proc"), then the callback it came from, if any. An error logged from
// inside it is not passed on again.
Log_Error_Proc :: #type proc(text, origin: string)

// nv's logger. `tag` is logcat's (at most 31 bytes; elsewhere unused).
logger :: proc(tag := "nv", on_error: Log_Error_Proc = nil) -> runtime.Logger {
	n := copy(g_log_cfg.tag[:len(g_log_cfg.tag) - 1], tag)
	g_log_cfg.tag[n] = 0
	g_log_cfg.on_error = on_error
	log_platform_init()
	return {log_proc, nil, log_lowest(), {}}
}

// The lowest level `logger` lets through: NV_LOG_LEVEL, else by the build's optimization.
log_lowest :: proc() -> runtime.Logger_Level {
	switch LOG_LEVEL {
	case "debug": return .Debug
	case "info":  return .Info
	case "warn":  return .Warning
	case "error": return .Error
	}
	return .Debug when ODIN_OPTIMIZATION_MODE == .None else .Warning
}

// The callback of the app's that nv is running on this thread, with those it runs inside:
// `in button "Save" on_click (settings.odin:88, page "Settings"); from page "Home" build`, or ""
// outside one. Written into `buf`, cut to fit.
callback_context :: proc(buf: []u8) -> string {
	b := strings.builder_from_bytes(buf)
	if g_log_callback_context != nil do g_log_callback_context(&b)
	return strings.to_string(b)
}

// Writes the callback nv is running, false for none: callback_trace.odin's, so that this file and
// the sinks still build on their own (nil there: no context).
@(private)
g_log_callback_context: proc(b: ^strings.Builder) -> bool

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
log_dispatch_error :: proc(text: string, level: runtime.Logger_Level, loc: runtime.Source_Code_Location) {
	if level < .Error || g_log_cfg.on_error == nil || g_log_in_hook do return
	g_log_in_hook = true
	defer g_log_in_hook = false
	buf: [1024]u8
	b := strings.builder_from_bytes(buf[:])
	origin := strings.trim_right(log_format_header(&b, level, -1, g_log_thread, loc), ": ")
	origin = string(buf[:len(origin) + len(log_callback_suffix(buf[len(origin):], level))])
	g_log_cfg.on_error(text, origin)
}

// " (in ..)" for a warning or worse logged inside a callback, else "": what the sinks add to the line.
@(private)
log_callback_suffix :: proc(buf: []u8, level: runtime.Logger_Level) -> string {
	if level < .Warning || g_log_callback_context == nil do return ""
	b := strings.builder_from_bytes(buf)
	strings.write_string(&b, " (")
	if !g_log_callback_context(&b) do return ""
	strings.write_byte(&b, ')')
	return strings.to_string(b)
}

// The assertion_failure_proc `run` installs when the app kept the runtime's: a Fatal line through
// nv's logger, which adds the callback it failed in, then the trap.
@(private)
log_assertion_failure :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	l := context.logger
	if l.procedure == log_proc && l.lowest_level <= .Fatal {
		buf: [1024]u8
		b := strings.builder_from_bytes(buf[:])
		strings.write_string(&b, prefix)
		if message != "" do strings.write_string(&b, ": ")
		strings.write_string(&b, message)
		text := strings.to_string(b)
		l.procedure(l.data, .Fatal, text, l.options, loc)
		runtime.trap()
	}
	runtime.default_assertion_failure_proc(prefix, message, loc)
}

@(private)
log_level_letter :: proc(level: runtime.Logger_Level) -> string {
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
log_level_color :: proc(level: runtime.Logger_Level) -> (letter, text: string) {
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
log_format_header :: proc(b: ^strings.Builder, level: runtime.Logger_Level, local_ms: i64, thread: string, loc: runtime.Source_Code_Location, color := false) -> string {
	paint :: proc(b: ^strings.Builder, color: bool, code: string) {
		if color do strings.write_string(b, code != "" ? code : LOG_RESET)
	}
	// `n` zero-padded to `width` digits, then `after`.
	digits :: proc(b: ^strings.Builder, n: i64, width: int, after: u8) {
		buf: [20]u8
		s := strconv.write_int(buf[:], n, 10)
		for _ in len(s) ..< width do strings.write_byte(b, '0')
		strings.write_string(b, s)
		strings.write_byte(b, after)
	}
	letter_color, text_color := log_level_color(level)
	if local_ms >= 0 {
		d := local_ms % 86_400_000
		paint(b, color, LOG_DIM)
		digits(b, d / 3_600_000, 2, ':')
		digits(b, d / 60_000 % 60, 2, ':')
		digits(b, d / 1000 % 60, 2, '.')
		digits(b, d % 1000, 3, ' ')
	}
	paint(b, color, letter_color)
	strings.write_string(b, log_level_letter(level))
	paint(b, color, LOG_RESET)
	strings.write_byte(b, ' ')
	if thread != "" {
		paint(b, color, LOG_THREAD)
		strings.write_byte(b, '[')
		strings.write_string(b, thread)
		strings.write_string(b, "] ")
	}
	file := loc.file_path
	if i := strings.last_index_any(file, "/\\"); i >= 0 do file = file[i + 1:]
	paint(b, color, LOG_WHERE)
	strings.write_string(b, file)
	strings.write_byte(b, ':')
	strings.write_int(b, int(loc.line))
	paint(b, color, LOG_DIM)
	strings.write_byte(b, ' ')
	strings.write_string(b, log_proc_name(loc.procedure))
	strings.write_byte(b, ':')
	paint(b, color, text_color)
	strings.write_byte(b, ' ')
	return strings.to_string(b^)
}
