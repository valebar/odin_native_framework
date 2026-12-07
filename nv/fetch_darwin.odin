#+build darwin
#+private
package nv

// Downloads (bitmap_fetch, http_get) on macOS / iOS: a detached raw pthread per download runs the
// blocking `_http_get` (cg.odin) and hands the result to the UI thread with `_post_main`, which
// calls fetch_notify from the main queue. Raw pthread rather than core:thread, whose Darwin file
// (thread_name_darwin.odin) links `System.framework`, which the iPhoneSimulator SDK lacks.
// Assets are files next to the executable (inside the .app on iOS).

import "base:runtime"
import "core:sys/posix"

@(private)
_asset_read :: proc(path: string, allocator := context.allocator) -> []u8 {
	return asset_read_file(path, allocator)
}

@(private)
_fetch_start :: proc(f: ^Fetch) {
	tid: posix.pthread_t
	if posix.pthread_create(&tid, nil, fetch_worker, f) != .NONE {
		_post_main(f) // no data: reported as a failed download
		return
	}
	posix.pthread_detach(tid)
}

// Only the request's fields and `status` / `data` are touched here; `_http_get` allocates `data`
// on the heap. A log call's temp blocks go with the thread.
@(private)
fetch_worker :: proc "c" (arg: rawptr) -> rawptr {
	context = runtime.default_context()
	defer runtime.default_temp_allocator_destroy(&runtime.global_default_temp_allocator_data)
	context.logger = g_main_ctx.logger
	log_thread_name("fetch")
	f := (^Fetch)(arg)
	_http_get(f)
	_post_main(f)
	return nil
}
