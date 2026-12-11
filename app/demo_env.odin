#+build !js
package main

import "core:os"
import "core:strings"
import nv "../nv"

_ :: os
_ :: strings
_ :: nv

// Debug builds: NV_DEMO=controls | controls-dialog | stock | stock-menu | stock-form | stock-form-menu | scaffold in the environment opens that page
// at start, for click-throughs without input (iOS: SIMCTL_CHILD_NV_DEMO).
demo_from_env :: proc() {
	when ODIN_DEBUG {
		@(static) done: bool
		if done do return
		done = true
		demo := os.get_env("NV_DEMO", context.temp_allocator)
		if demo == "" do return
		nv.post_after(300, proc(user: rawptr) {
			switch (^string)(user)^ {
			case "controls", "controls-dialog": push_controls_demo()
			case "stock", "stock-menu", "stock-form", "stock-form-menu": push_stock_demo()
			case "scaffold": push_scaffold_demo()
			}
			if (^string)(user)^ == "stock-menu" do nv.post_after(500, proc(_: rawptr) { stock_menu_open() }, nil)
			if (^string)(user)^ == "stock-form" do nv.post_after(500, proc(_: rawptr) { stock_form_open() }, nil)
			if (^string)(user)^ == "stock-form-menu" do nv.post_after(500, proc(_: rawptr) { stock_form_open(menu = true) }, nil)
			if (^string)(user)^ == "controls-dialog" do nv.post_after(300, proc(_: rawptr) { controls_ask_delete() }, nil)
		}, new_clone(strings.clone(demo)))
	}
}
