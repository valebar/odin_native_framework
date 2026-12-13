#+build !js
package main

import "core:fmt"
import "core:os"
import "core:strings"
import nv "../nv"

_ :: fmt
_ :: os
_ :: strings
_ :: nv

// Debug builds: NV_DEMO=controls | controls-tint | controls-dialog | controls-pick | controls-pick-end | stock | stock-menu | stock-form | stock-form-menu | scaffold | text in the environment opens that page
// at start, for click-throughs without input (iOS: SIMCTL_CHILD_NV_DEMO). With automation (macOS
// and Windows), NV_TAP=<key or text> taps that element at 1.2 s and NV_SHOT=<path> writes the
// window as a PNG at 1.8 s, where screen capture is not allowed.
demo_from_env :: proc(s: ^State) {
	// NV_DEMO=bench-<kind> (rects, lines, text, spaced, mixed; release builds too): the Bench runs
	// that workload at start.
	if demo := os.get_env("NV_DEMO", context.temp_allocator); strings.has_prefix(demo, "bench-") {
		@(static) bench_done: bool
		if bench_done do return
		bench_done = true
		for kind in Bench_Kind do if strings.equal_fold(fmt.tprint(kind), demo[len("bench-"):]) {
			b := push_bench(s)
			b.kind = kind
			nv.post_after(800, proc(user: rawptr) { b := (^Bench)(user); bench_start(b, b.kind) }, b)
		}
		return
	}
	when ODIN_DEBUG {
		@(static) done: bool
		if done do return
		done = true
		if tap := os.get_env("NV_TAP", context.temp_allocator); tap != "" {
			nv.automation_enable()
			nv.post_after(1200, proc(user: rawptr) {
				key := (^string)(user)^
				for e in nv.automation_snapshot(context.temp_allocator) do if e.key == key || e.text == key {
					nv.automation_tap(e.rect.x + e.rect[2] / 2, e.rect.y + e.rect[3] / 2)
					return
				}
				fmt.eprintln("NV_TAP: no element", key)
			}, new_clone(strings.clone(tap)))
		}
		if shot := os.get_env("NV_SHOT", context.temp_allocator); shot != "" {
			nv.automation_enable()
			nv.post_after(1800, proc(user: rawptr) {
				path := (^string)(user)^
				png, _, _, ok := nv.automation_png(2, context.temp_allocator)
				if !ok || os.write_entire_file(path, png) != nil do fmt.eprintln("NV_SHOT: no picture for", path)
			}, new_clone(strings.clone(shot)))
		}
		demo := os.get_env("NV_DEMO", context.temp_allocator)
		if demo == "" do return
		nv.post_after(300, proc(user: rawptr) {
			switch (^string)(user)^ {
			case "controls", "controls-dialog", "controls-pick", "controls-pick-end": push_controls_demo()
			case "controls-tint": controls_show_tint(push_controls_demo())
			case "stock", "stock-menu", "stock-form", "stock-form-menu": push_stock_demo()
			case "scaffold": push_scaffold_demo()
			case "text": push_text_demo()
			}
			if (^string)(user)^ == "stock-menu" do nv.post_after(500, proc(_: rawptr) { stock_menu_open() }, nil)
			if (^string)(user)^ == "stock-form" do nv.post_after(500, proc(_: rawptr) { stock_form_open() }, nil)
			if (^string)(user)^ == "stock-form-menu" do nv.post_after(500, proc(_: rawptr) { stock_form_open(menu = true) }, nil)
			if (^string)(user)^ == "controls-dialog" do nv.post_after(300, proc(_: rawptr) { controls_ask_delete() }, nil)
			if (^string)(user)^ == "controls-pick" do nv.post_after(300, proc(_: rawptr) { controls_pick() }, nil)
			if (^string)(user)^ == "controls-pick-end" do nv.post_after(300, proc(_: rawptr) { controls_pick(at_end = true) }, nil)
		}, new_clone(strings.clone(demo)))
	}
}
