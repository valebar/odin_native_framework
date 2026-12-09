#+build js
#+private
package nv

// Web file dialogs (nv.js): a hidden file input reads the chosen file, a Blob download saves one.
// Both answer through nv_web_file.

import "core:strings"

// No folder dialog here: .Failed, after the call.
@(private)
_file_request :: proc(r: ^File_Request) {
	switch {
	case r.folder: file_fail_later(r)
	case r.save:   web_file_save(r)
	case:          web_file_open(r)
	}
}

@(private)
web_file_open :: proc(r: ^File_Request) {
	if r.path != "" { // no files to copy to
		file_fail_later(r)
		return
	}
	accept := make([]string, len(r.extensions), context.temp_allocator)
	for e, i in r.extensions do accept[i] = strings.concatenate({".", e}, context.temp_allocator)
	js_file_open(r, strings.join(accept, ",", context.temp_allocator))
}

@(private)
web_file_save :: proc(r: ^File_Request) {
	if r.path != "" || r.location { // no files to save from, no location picker
		file_fail_later(r)
		return
	}
	name := r.name
	if name == "" do name = len(r.extensions) > 0 ? strings.concatenate({"file.", r.extensions[0]}, context.temp_allocator) : "file"
	js_file_save(r, name, r.data)
}

@(private)
_file_publish :: proc(r: ^Publish_Request) {
	post_main_as(proc(data: rawptr) { publish_notify((^Publish_Request)(data), .Failed, "") }, r, "")
}
