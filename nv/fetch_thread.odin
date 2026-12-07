#+build windows, linux:default
#+private
package nv

// Downloads (bitmap_fetch, http_get) on Windows and Linux (NvFetch.java runs Android's; Apple uses
// a raw pthread, fetch_darwin.odin): a worker thread per download runs the blocking `_http_get`
// and hands the result to the UI thread with `_post_main`, which calls fetch_notify from the event
// loop. Assets are files next to the executable.

import "base:runtime"
import "core:thread"

@(private)
_asset_read :: proc(path: string, allocator := context.allocator) -> []u8 {
	return asset_read_file(path, allocator)
}

@(private)
_fetch_start :: proc(f: ^Fetch) {
	thread.create_and_start_with_data(f, fetch_worker, runtime.default_context(), self_cleanup = true)
}

// Only the request's fields and `status` / `data` are touched here; `_http_get` allocates `data`
// on the heap. A log call's temp blocks go with the thread (core:thread leaves them to a thread
// started with its own context).
@(private)
fetch_worker :: proc(data: rawptr) {
	defer runtime.default_temp_allocator_destroy(&runtime.global_default_temp_allocator_data)
	context.logger = g_main_ctx.logger
	log_thread_name("fetch")
	f := (^Fetch)(data)
	_http_get(f)
	_post_main(f)
}
