#+build linux:android
#+private
package nv

// log.odin's sink on Android: logcat at the level's priority under the logger's tag (logcat has
// the time). Nothing is allocated.

import "core:log"
import "core:strings"

log_platform_init :: proc() {}

log_proc :: proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
	header_buf: [512]u8
	b := strings.builder_from_bytes(header_buf[:])
	header := log_format_header(&b, level, -1, g_log_thread, location)
	prio: i32 = 3 // ANDROID_LOG_DEBUG
	switch {
	case level >= .Fatal:   prio = 7
	case level >= .Error:   prio = 6
	case level >= .Warning: prio = 5
	case level >= .Info:    prio = 4
	}
	tag := cstring(&g_log_cfg.tag[0])
	suffix_buf: [512]u8
	suffix := log_callback_suffix(suffix_buf[:], level)
	// logcat cuts an entry at about 4 KiB: longer lines go in pieces, split between UTF-8 sequences.
	LOGCAT_MAX :: 4000
	buf: [LOGCAT_MAX + 1]u8
	n := copy(buf[:LOGCAT_MAX], header)
	rest, next := text, suffix
	for {
		take := min(len(rest), LOGCAT_MAX - n)
		if take < len(rest) do for take > 1 && rest[take] & 0xC0 == 0x80 do take -= 1
		n += copy(buf[n:], rest[:take])
		rest = rest[take:]
		if len(rest) == 0 && len(next) > 0 && n + len(next) <= LOGCAT_MAX {
			n += copy(buf[n:], next) // the suffix joins the line when it fits
			next = ""
		}
		buf[n] = 0
		__android_log_write(prio, tag, cstring(&buf[0]))
		if len(rest) == 0 {
			if len(next) == 0 do break
			rest, next = next, ""
		}
		n = 0
	}
	log_dispatch_error(text, level, location)
}
