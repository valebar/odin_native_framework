#+build-project-name fmt
#+build !js
package nvfmt

import cfmt "core:fmt"
import "core:strings"
import "core:testing"

@(private = "file")
Weight :: enum { Thin = 100, Regular = 400, Bold = 700 }

@(private = "file")
Insets :: struct { left, top, right, bottom: f64 }

@(private = "file")
Tagged :: struct { name: string, size: [2]int, on: bool, weight: Weight }

@(test)
test_lite_matches_core_fmt :: proc(t: ^testing.T) {
	Case :: struct { format: string, args: []any }
	cases := []Case{
		{"plain %% text", nil},
		{`{{"type":"Point","coordinates":[%.7f,%.7f]}}`, {14.5, 46.05}},
		{"a }} b } c {{", nil},
		{"%s and %s", {"a", "b"}},
		{"%d %d %d", {7, -12, i64(9_000_000_000)}},
		{"%d %d %d", {u8(255), u16(65535), u32(4_000_000_000)}},
		{"%02d:%02d:%02d.%03d", {5, 4, 59, 7}},
		{"%04d-%02d-%02d %02d:%02d:%02d", {2026, 12, 19, 0, 9, 5}},
		{"%04d|%04d|%5d|%-4d|", {-5, 12345, 42, 7}},
		{"%v %v %v %v %v", {24.0, 1.5, 0.1, f64(1e21), f32(2.25)}},
		{"%v %v %v", {f64(1e-7), -0.5, f64(123456789)}},
		{"%v %v %f %v", {max(f64) * 2, -max(f64) * 2, max(f64) * 2, f32(-0.0)}},
		{"%.2f %.3f %.2fpx %f", {3.14159, -0.0005, 12.0, 1.5}},
		{"rgba(%d, %d, %d, %.3f)", {255, 128, 0, 0.5}},
		{"%v %v %v", {true, false, 'x'}},
		{"%v %v %v", {Weight.Bold, Weight.Thin, Weight(5)}},
		{"%q %q", {`a"b\c`, "line\nnext\ttab\x01"}},
		{"%q", {"čšž é"}},
		{"%v", {Insets{1, 2.5, 0, -3}}},
		{"%v", {Tagged{"n", {1, 2}, true, .Regular}}},
		{"%v %v", {[3]int{1, 2, 3}, []string{"a", "b"}}},
		{"%s", {cstring("c")}},
		{"%vpx", {24.0}},
		{"%v %v %v", {rawptr(uintptr(0x1f2e3d4c)), (^int)(uintptr(0xabc)), rawptr(nil)}},
		{"missing %d %s", {1}},
	}
	for c in cases {
		got := lite_tprintf(c.format, ..c.args)
		want := cfmt.tprintf(c.format, ..c.args)
		testing.expectf(t, got == want, "%q: lite %q, core:fmt %q", c.format, got, want)
	}
}

@(test)
test_lite_print_separates_every_operand :: proc(t: ^testing.T) {
	testing.expect_value(t, lite_tprint("a", 1, "b", 2.5, 3), cfmt.tprint("a", 1, "b", 2.5, 3))
	testing.expect_value(t, lite_tprint(Weight.Bold), "Bold")
	testing.expect_value(t, lite_tprint(400), "400")
	testing.expect_value(t, lite_tprint("x", "y", sep = ""), "xy")
	s := lite_aprint(1.25, allocator = context.allocator)
	defer delete(s)
	testing.expect_value(t, s, "1.25")
}

@(test)
test_lite_bprintf_cuts_at_the_buffer :: proc(t: ^testing.T) {
	buf: [8]u8
	testing.expect_value(t, lite_bprintf(buf[:], "%s: %s", "abc", "defghij"), "abc: def")
}

@(test)
test_lite_sbprintf_appends :: proc(t: ^testing.T) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, "at ")
	testing.expect_value(t, lite_sbprintf(&b, "%s:%d", "f.odin", 12), "at f.odin:12")
}
