#+build darwin, windows, linux:default
#+private
package nv

// log.odin's sink on the desktops and iOS: stdout below warnings, stderr from them, a line at a
// time. Nothing is allocated, so threads without a temp allocator of their own can log.

import "core:c/libc"
import "core:log"
import "core:os"
import "core:strings"
import "core:sync"
import "core:terminal"
import "core:time"

g_log: struct {
	mu:        sync.Mutex,
	offset_ms: i64, // local time less UTC, read again each UTC hour (DST)
	hour:      i64, // the UTC hour offset_ms was read in
	color:     [2]bool, // stdout, stderr: terminals that take colours
}

log_platform_init :: proc() {
	sync.guard(&g_log.mu) // another thread may be logging
	log_refresh_offset(time.to_unix_seconds(time.now()))
	on := terminal.color_enabled // NO_COLOR and the like
	g_log.color = {on && terminal.is_terminal(os.stdout), on && terminal.is_terminal(os.stderr)}
}

log_proc :: proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
	header_buf: [512]u8
	b := strings.builder_from_bytes(header_buf[:])
	now_ms := time.to_unix_nanoseconds(time.now()) / 1_000_000
	err := level >= .Warning
	f := err ? os.stderr : os.stdout
	suffix_buf: [512]u8
	suffix := log_callback_suffix(suffix_buf[:], level)
	{
		sync.guard(&g_log.mu)
		color := g_log.color[int(err)]
		tail := color ? LOG_RESET + "\n" : "\n"
		if now_ms / 3_600_000 != g_log.hour do log_refresh_offset(now_ms / 1000)
		header := log_format_header(&b, level, now_ms + g_log.offset_ms, g_log_thread, location, color)
		// One write when it fits, so writers outside the lock can't land inside the line.
		line_buf: [4096]u8
		if len(header) + len(text) + len(suffix) + len(tail) <= len(line_buf) {
			n := copy(line_buf[:], header)
			n += copy(line_buf[n:], text)
			n += copy(line_buf[n:], suffix)
			n += copy(line_buf[n:], tail)
			_, _ = os.write(f, line_buf[:n])
		} else {
			_, _ = os.write_string(f, header)
			_, _ = os.write_string(f, text)
			_, _ = os.write_string(f, suffix)
			_, _ = os.write_string(f, tail)
		}
	}
	log_dispatch_error(text, level, location)
}

log_refresh_offset :: proc(unix_s: i64) {
	g_log.offset_ms = log_local_offset_s(unix_s) * 1000
	g_log.hour = unix_s / 3600
}

// Seconds east of UTC at `unix_s` (libc's localtime).
log_local_offset_s :: proc(unix_s: i64) -> i64 {
	t := libc.time_t(unix_s)
	lt := libc.localtime(&t)
	if lt == nil do return 0
	local := log_days_from_civil(i64(lt.tm_year) + 1900, i64(lt.tm_mon) + 1, i64(lt.tm_mday)) * 86400 +
		i64(lt.tm_hour) * 3600 + i64(lt.tm_min) * 60 + i64(lt.tm_sec)
	return local - unix_s
}

// Days since 1970-01-01 of a proleptic Gregorian date (Howard Hinnant's days_from_civil).
log_days_from_civil :: proc(y, m, d: i64) -> i64 {
	y := m <= 2 ? y - 1 : y
	era := (y >= 0 ? y : y - 399) / 400
	yoe := y - era * 400
	doy := (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
	doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
	return era * 146097 + doe - 719468
}
