#+build-project-name nv
#+build !js
package nv

import "core:fmt"
import "core:os"
import "core:testing"

Mock_Files :: struct {
	log: [dynamic]string,
}

mock_files_open :: proc(f: ^Mock_Files) {
	file_open({extensions = {"json"}, user = f, on_done = proc(user: rawptr, status: File_Status, name: string, data: []u8) {
		f := (^Mock_Files)(user)
		append(&f.log, fmt.aprintf("open %v %s %s depth %d", status, name, string(data), g_callback_depth, allocator = mock_allocator()))
	}})
}

mock_files_page :: proc(f: ^Mock_Files) -> Page {
	return {title = "F", user = f, build = proc(user: rawptr, _: Page_Handle) -> View { return view(label_create({text = "f"})) },
		on_pop = proc(user: rawptr) { append(&(^Mock_Files)(user).log, "on_pop") }}
}

// The bytes arrive inside a callback bracket, with the chosen name only (no directory).
@(test)
test_file_open_delivers_bytes :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	mock_log_clear()
	mock_files_open(&f)
	expect_log(t, "file_open json")
	testing.expect_value(t, len(f.log), 0)
	mock_file_finish(0, .Ok, "/tmp/dir/config.json", transmute([]u8)string("{}"))
	testing.expect_value(t, len(f.log), 1)
	testing.expect_value(t, f.log[0], "open Ok config.json {} depth 1")
	testing.expect(t, g_file_request == nil)
}

// A folder comes back whole: its full path, inside a callback bracket.
@(test)
test_folder_open_delivers_path :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	mock_log_clear()
	folder_open({title = "Setups", user = &f, on_done = proc(user: rawptr, status: File_Status, path: string) {
		f := (^Mock_Files)(user)
		append(&f.log, fmt.aprintf("folder %v %s depth %d", status, path, g_callback_depth, allocator = mock_allocator()))
	}})
	expect_log(t, "folder_open Setups")
	testing.expect_value(t, len(f.log), 0)
	mock_file_finish(0, .Ok, "/tmp/dir/setups")
	testing.expect_value(t, len(f.log), 1)
	testing.expect_value(t, f.log[0], "folder Ok /tmp/dir/setups depth 1")
	testing.expect(t, g_file_request == nil)
}

// The data is copied at the call: the app may change or free its slice right after.
@(test)
test_file_save_copies_data :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	mock_log_clear()
	data := []u8{'a', 'b', 'c'}
	saved: string
	file_save({suggested_name = "dev.json", extensions = {"json"}, data = data, user = &saved, on_done = proc(user: rawptr, status: File_Status, name: string) {
		(^string)(user)^ = fmt.aprintf("%v %s", status, name, allocator = mock_allocator())
	}})
	data[0] = 'x'
	expect_log(t, "file_save dev.json 3")
	testing.expect_value(t, string(mock.files[0].data), "abc")
	mock_file_finish(0, .Ok, "chosen.json")
	testing.expect_value(t, saved, "Ok chosen.json")
}

// A second dialog cancels the first at once; the first's late answer reaches nobody.
@(test)
test_file_new_request_cancels_old :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	mock_files_open(&f)
	mock_files_open(&f)
	testing.expect_value(t, len(f.log), 1)
	testing.expect_value(t, f.log[0], "open Cancelled   depth 1")
	mock_file_finish(0, .Ok, "late.json", transmute([]u8)string("x"))
	testing.expect_value(t, len(f.log), 1)
	mock_file_finish(1, .Failed)
	testing.expect_value(t, f.log[1], "open Failed   depth 1")
}

// A dialog of a page that pops is cancelled before the page's on_pop.
@(test)
test_file_page_pop_cancels_before_on_pop :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run({title = "Root", build = proc(user: rawptr, _: Page_Handle) -> View { return view(label_create({text = "root"})) }})
	push(mock_files_page(&f))
	mock_files_open(&f)
	pop()
	testing.expect_value(t, len(f.log), 2)
	testing.expect_value(t, f.log[0], "open Cancelled   depth 1")
	testing.expect_value(t, f.log[1], "on_pop")
	mock_file_finish(0, .Ok, "late.json")
	testing.expect_value(t, len(f.log), 2)
}

// A location keeps the whole chosen path and writes nothing; it answers like a save.
@(test)
test_file_choose_location_keeps_full_path :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	mock_log_clear()
	got: string
	file_choose_location({title = "Save log.txt", suggested_name = "log.txt", user = &got, on_done = proc(user: rawptr, status: File_Status, target: string) {
		(^string)(user)^ = fmt.aprintf("%v %s depth %d", status, target, g_callback_depth, allocator = mock_allocator())
	}})
	expect_log(t, "file_save log.txt 0")
	testing.expect(t, mock.files[0].location)
	mock_file_finish(0, .Ok, "/tmp/dir/log.txt")
	testing.expect_value(t, got, "Ok /tmp/dir/log.txt depth 1")
	testing.expect(t, g_file_request == nil)
}

// A publish to a path copies the file after the call, inside a callback bracket, with the target's
// base name; it survives the page that asked.
@(test)
test_file_publish_copies_to_path :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	mock.publish_copy = true
	run({title = "Root", build = proc(user: rawptr, _: Page_Handle) -> View { return view(label_create({text = "root"})) }})
	tmp, _ := os.temp_directory(mock_allocator())
	dir := fmt.aprintf("%s/nv_publish_test", tmp, allocator = mock_allocator()) // timers clear the temp allocator
	_ = os.make_directory(dir)
	defer os.remove_all(dir)
	src, dst := fmt.aprintf("%s/src.bin", dir, allocator = mock_allocator()), fmt.aprintf("%s/out.bin", dir, allocator = mock_allocator())
	testing.expect(t, os.write_entire_file(src, transmute([]u8)string("payload")) == nil)
	got: string
	file_publish({target = dst, from_path = src, user = &got, on_done = proc(user: rawptr, status: File_Status, name: string) {
		(^string)(user)^ = fmt.aprintf("%v %s depth %d", status, name, g_callback_depth, allocator = mock_allocator())
	}})
	testing.expect_value(t, got, "")
	mock_fire_timers()
	testing.expect_value(t, got, "Ok out.bin depth 1")
	data, err := os.read_entire_file(dst, context.temp_allocator)
	testing.expect_value(t, err, nil)
	testing.expect_value(t, string(data), "payload")
}

// A publish goes through the backend and is answered once, later, inside a callback bracket; it is
// not tied to the page that asked, so a pop leaves it alone. A failure names nothing.
@(test)
test_file_publish_reaches_backend :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	push(mock_files_page(&f))
	mock_log_clear()
	done :: proc(user: rawptr, status: File_Status, name: string) {
		append(&(^Mock_Files)(user).log, fmt.aprintf("published %v %q depth %d", status, name, g_callback_depth, allocator = mock_allocator()))
	}
	file_publish({target = "content://docs/run.dxd", from_path = "/tmp/run.dxd", user = &f, on_done = done})
	file_publish({target = "/tmp/out/run2.dxd", from_path = "/tmp/run2.dxd", user = &f, on_done = done})
	file_publish({target = "/tmp/out/left.dxd", from_path = "/tmp/left.dxd"}) // never answered: mock_end ends it
	expect_log(t, "file_publish content://docs/run.dxd from /tmp/run.dxd", "file_publish /tmp/out/run2.dxd from /tmp/run2.dxd",
		"file_publish /tmp/out/left.dxd from /tmp/left.dxd")
	testing.expect_value(t, len(f.log), 0)
	pop()
	mock_publish_finish(0, .Ok, "run.dxd")
	mock_publish_finish(1, .Failed, "run2.dxd")
	testing.expect_value(t, len(f.log), 3)
	if len(f.log) == 3 {
		testing.expect_value(t, f.log[0], "on_pop")
		testing.expect_value(t, f.log[1], `published Ok "run.dxd" depth 1`)
		testing.expect_value(t, f.log[2], `published Failed "" depth 1`)
	}
}

// A path-only open hands back the whole path and reads nothing, where the desktop has it.
@(test)
test_file_open_path_only :: proc(t: ^testing.T) {
	mock_begin(t)
	defer mock_end(t)
	f: Mock_Files
	defer delete(f.log)
	run(mock_files_page(&f))
	got: string
	file_open({path_only = true, user = &got, on_done = proc(user: rawptr, status: File_Status, name: string, data: []u8) {
		(^string)(user)^ = fmt.aprintf("%v %s %d", status, name, len(data), allocator = mock_allocator())
	}})
	testing.expect_value(t, mock.files[0].location, FILE_OPEN_PATHS)
	mock_file_finish(0, .Ok, "/tmp/dir/big.dxd")
	testing.expect_value(t, got, FILE_OPEN_PATHS ? "Ok /tmp/dir/big.dxd 0" : "Ok big.dxd 0")
}
