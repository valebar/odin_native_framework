#+build js
#+private
package nv

// log.odin's sink on the web: the browser's console (it has the time; a debug build's page also
// posts it to nvbuild's server).

import "core:fmt"
import "core:log"
import "core:strings"

log_platform_init :: proc() {}

log_proc :: proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
	header_buf: [512]u8
	b := strings.builder_from_bytes(header_buf[:])
	header := log_format_header(&b, level, -1, g_log_thread, location)
	fd := level >= .Warning ? fmt.stderr : fmt.stdout
	suffix_buf: [512]u8
	suffix := log_callback_suffix(suffix_buf[:], level)
	// fmt prints through a 1 KiB buffer and drops what overflows, the newline too, which would
	// join the next line to this one: a longer line goes in pieces, cut between UTF-8 sequences.
	PIECE :: 1000
	if len(header) + len(text) + len(suffix) < PIECE {
		fmt.fprintln(fd, header, text, suffix, sep = "")
	} else {
		fmt.fprint(fd, header)
		for part in ([2]string{text, suffix}) {
			rest := part
			for len(rest) > 0 {
				take := min(len(rest), PIECE)
				if take < len(rest) do for take > 1 && rest[take] & 0xC0 == 0x80 do take -= 1
				fmt.fprint(fd, rest[:take])
				rest = rest[take:]
			}
		}
		fmt.fprintln(fd)
	}
	log_dispatch_error(text, level, location)
}
