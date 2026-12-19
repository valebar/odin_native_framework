#+build js
#+private
package nv

// log.odin's sink on the web: the browser's console (it has the time; a debug build's page also
// posts it to nvbuild's server).

import log "log"
import "core:strings"

foreign import "odin_env"

@(private = "file", default_calling_convention = "contextless")
foreign odin_env {
	write :: proc(fd: u32, p: []u8) --- // odin.js: 1 the console's log, 2 its errors
}

log_platform_init :: proc() {}

log_proc :: proc(data: rawptr, level: log.Level, text: string, options: log.Options, location := #caller_location) {
	header_buf: [512]u8
	b := strings.builder_from_bytes(header_buf[:])
	header := log_format_header(&b, level, -1, g_log_thread, location)
	suffix_buf: [512]u8
	suffix := log_callback_suffix(suffix_buf[:], level)
	// odin.js joins the pieces into one console line at the newline.
	for part in ([]string{header, text, suffix, "\n"}) do write(level >= .Warning ? 2 : 1, transmute([]u8)part)
	log_dispatch_error(text, level, location)
}
