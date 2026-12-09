#+build !js
#+private
package nv

// What the desktop and iOS file dialogs do with the chosen path: a save writes the request's bytes
// or copies its File_Save.from_path; an open reads the file or copies it to File_Open.copy_to.

import "core:io"
import "core:os"
import "core:strings"

// The save's file at `dest`.
@(private)
file_write_to :: proc(r: ^File_Request, dest: string) -> bool {
	if r.path != "" do return file_copy(r.path, dest)
	return os.write_entire_file(dest, r.data) == nil
}

// The open's file at `src`: its bytes (nv_heap), or none once copied to copy_to.
@(private)
file_read_from :: proc(r: ^File_Request, src: string) -> (data: []u8, ok: bool) {
	if r.path != "" do return nil, file_copy(src, r.path)
	bytes, err := os.read_entire_file(src, nv_heap())
	return bytes, err == nil
}

// Streams `src` into `dst` (made or truncated).
@(private)
file_copy :: proc(src, dst: string) -> bool {
	in_f, err := os.open(src)
	if err != nil do return false
	defer os.close(in_f)
	out_f, err2 := os.open(dst, {.Write, .Create, .Trunc}, os.Permissions_Default_File)
	if err2 != nil do return false
	buf := make([]u8, 256 * 1024, nv_heap())
	defer delete(buf, nv_heap())
	for {
		n, rerr := os.read(in_f, buf)
		if n > 0 {
			if _, werr := os.write(out_f, buf[:n]); werr != nil {
				os.close(out_f)
				return false
			}
		}
		if rerr == io.Error.EOF || (rerr == nil && n == 0) do break
		if rerr != nil {
			os.close(out_f)
			return false
		}
	}
	return os.close(out_f) == nil
}

// A file_publish whose target is a path: copied on the main thread, after the call.
@(private)
file_publish_copy :: proc(r: ^Publish_Request) {
	post_main_as(proc(data: rawptr) {
		r := (^Publish_Request)(data)
		context = r.ctx
		ok := file_copy(r.from_path, r.target)
		base := r.target
		if i := strings.last_index_any(base, "/\\"); i >= 0 do base = base[i + 1:]
		publish_notify(r, ok ? .Ok : .Failed, base)
	}, r, "")
}
