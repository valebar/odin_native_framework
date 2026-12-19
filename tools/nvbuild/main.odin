package nvbuild

// The build tool: one program for every platform, replacing per-OS shell scripts.
//
//   odin run tools/nvbuild -- [build|check|clean|test|ci] [--platform=windows|macos|ios|android|linux|web|all]
//                              [--release|--debug] [--no-run] [--sim="iPhone 17"] [--avd=Pixel_10] [--device=<serial>]
//                              [--team=<id>] [--port=8000] [--no-open] [--gtk=3|4] [--any-odin]
//
// `build` (the default) compiles app/ for the platform (this host when none is given), packages
// it (assets next to the executable, the iOS bundle, the APK, the web page) and runs it with the
// console attached (web: serves build/web and opens the browser, web.odin). `check` type-checks
// nv and app with -vet and -strict-style for one target, or every target with `all` (plus this
// tool and android/jnigen): the cross-target checks work from any host. `test` builds and runs the
// core's tests (nv/*_test.odin, against a mock backend) and the app's widget tests
// (app/tests, in nv's headless tester) on this host. `ci` is `check --platform=all`, then `test`: what has to pass before a push (there is no
// hosted CI). `clean` removes build/<platform>, or all of build/. On Linux, --gtk=3 builds and
// tests against GTK 3.24 instead of GTK 4 (-define:NV_GTK=3, into build/linux/gtk3); `check`
// covers both versions either way.
// Every command but `clean` first makes sure that odin is the pinned compiler (ODIN_PIN);
// --any-odin skips only the comparison with the pin, to try another compiler.
// Every command it spawns is echoed with a leading `+`, and the first failing one ends the build
// with its exit code. The output lives under build/<platform>/; the tool's own binary is left in
// the cwd by `odin run` (nvbuild, gitignored), which is why the package is not called `build`.
// The tool never frees: it is a short-lived process.

import "core:flags"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"

Command  :: enum { build, check, clean, test, ci }
Platform :: enum { host, windows, macos, ios, android, linux, web, all } // lowercase: flags matches the names

Options :: struct {
	command:  Command  `args:"pos=0" usage:"build (the default: build, package and run) | check | clean | test (the core's and the app's tests, on this host) | ci (check all, then test)"`,
	platform: Platform `usage:"windows | macos | ios | android | linux | web (default: this host); all for check and clean"`,
	release:  bool     `usage:"optimized build (-o:speed)"`,
	debug:    bool     `usage:"debug build (-debug), the default"`,
	no_run:   bool     `usage:"build and package only, do not launch the app"`,
	sim:      string   `usage:"iOS simulator, by name or UDID, to boot, install on and launch (default: iPhone 17)"`,
	avd:      string   `usage:"Android AVD to start when no device is attached (default: Pixel_10)"`,
	device:   string   `usage:"Android: device serial from adb devices (default: the only attached device, else the emulator started from --avd). iOS: a physical device, by name or UDID from xcrun devicectl list devices (default: the simulator)"`,
	team:     string   `usage:"Apple team id whose provisioning profile signs an iOS device build (default: the first profile that fits)"`,
	no_open:  bool     `usage:"web: serve without opening the browser (reload the tab that is already open)"`,
	port:     int      `usage:"web: the port the dev server listens on, on 127.0.0.1 (default: 8000)"`,
	gtk:      int      `usage:"linux: build and test against GTK 3 (3.24) or 4 (default: 4); check covers both"`,
	any_odin: bool     `usage:"do not require the pinned Odin (ODIN_PIN): try another compiler before moving the pin"`,
}

SIM_DEFAULT :: "iPhone 17"
AVD_DEFAULT :: "Pixel_10"

// The Odin this repo is built with, as `odin version` prints it; only the hash is compared. How the
// compiler links a shared library decides how libapp.so starts (nv/app_android.odin), so the pin
// moves only through the upgrade steps in CLAUDE.md (Commands, compiler pin).
ODIN_PIN :: "dev-2026-12:709b1cf51"

ROOT :: #directory + "/../.." // the repo, whatever the cwd `odin run` was given

main :: proc() {
	root, _ := os.clean_path(ROOT, context.allocator)
	if err := os.set_working_directory(root); err != nil do fail("cannot enter %s: %v", root, err)

	opt: Options
	flags.parse_or_exit(&opt, os.args, .Unix)
	if opt.release && opt.debug do fail("--release and --debug exclude each other")
	if opt.sim == "" do opt.sim = SIM_DEFAULT
	if opt.avd == "" do opt.avd = AVD_DEFAULT
	if opt.platform == .host do opt.platform = host_platform()
	if opt.gtk == 0 do opt.gtk = 4
	if opt.gtk != 3 && opt.gtk != 4 do fail("--gtk is 3 or 4, not %d", opt.gtk)
	if opt.gtk == 3 && opt.platform != .linux && (opt.command == .build || opt.command == .test) {
		fail("--gtk=3 is for the linux platform, not %v", opt.platform)
	}
	if opt.command != .clean do odin_pin_check(opt.any_odin) // clean compiles nothing

	start := time.tick_now()
	switch opt.command {
	case .build:
		#partial switch opt.platform {
		case .windows: build_windows(opt)
		case .macos:   build_macos(opt)
		case .ios:     build_ios(opt)
		case .android: build_android(opt)
		case .linux:   build_linux(opt)
		case .web:     build_web(opt)
		case:          fail("build needs one platform, not %v", opt.platform)
		}
	case .check: check(opt)
	case .clean: clean(opt)
	case .test:  test(opt)
	case .ci:    ci(opt)
	}
	fmt.printfln("nvbuild: %v done in %.1fs", opt.command, time.duration_seconds(time.tick_since(start)))
}

host_platform :: proc() -> Platform {
	#partial switch ODIN_OS {
	case .Windows: return .windows
	case .Darwin:  return .macos
	case .Linux:   return .linux
	}
	fail("no backend for %v", ODIN_OS)
}

fail :: proc(format: string, args: ..any) -> ! {
	fmt.eprint("nvbuild: ")
	fmt.eprintfln(format, ..args)
	os.exit(1)
}

// ---- compiler pin ----

// Stops unless the compiler is the pinned one: the one that built this tool (`odin run` rebuilds
// it every time) and the `odin` on PATH that the tool spawns. They are normally the same binary;
// a stale ./nvbuild or an odin run by its full path makes them differ. `any_odin` skips only the
// comparison with the pin: the two must still be one compiler (the same hash, or, when both have
// at least 7 characters, one a prefix of the other; two compilers built without a hash cannot be
// told apart). So --any-odin tries another compiler only when that compiler both builds the tool
// and is first on PATH (`odin run tools/nvbuild` with it first on PATH).
odin_pin_check :: proc(any_odin: bool) {
	version, ok := capture_quiet("odin", "version") // "odin version dev-2026-09-nightly:a2fb372"
	if !ok do fail("cannot run `odin version`: the Odin that builds this repo must be on PATH (pinned: %s)", ODIN_PIN)
	path_hash := odin_hash(version)
	if any_odin {
		fmt.printfln("nvbuild: --any-odin: %s on PATH (this tool: Odin %s:%s), the pin is %s", version, ODIN_VERSION, ODIN_VERSION_HASH, ODIN_PIN)
		if path_hash != ODIN_VERSION_HASH && !odin_hash_match(path_hash, ODIN_VERSION_HASH) {
			fail("the odin on PATH is %q, but this tool was built by Odin %s:%s: run it with the odin on PATH", version, ODIN_VERSION, ODIN_VERSION_HASH)
		}
		return
	}
	pin := odin_hash(ODIN_PIN)
	if !odin_hash_match(ODIN_VERSION_HASH, pin) {
		fail("this tool was built by Odin %s:%s, but the repo is pinned to %s: run the tool with that one (`odin run tools/nvbuild` with it installed and first on PATH), or pass --any-odin to use this one (it must also be the odin on PATH)", ODIN_VERSION, ODIN_VERSION_HASH, ODIN_PIN)
	}
	if !odin_hash_match(path_hash, pin) do fail("the odin on PATH is %q, not the pinned %s that built this tool: put the pinned odin first on PATH (to try the other one, run `odin run tools/nvbuild` with it first on PATH and pass --any-odin)", version, ODIN_PIN)
}

// The git hash in a version's last word: "odin version dev-2026-09-nightly:a2fb372" -> "a2fb372";
// "" for a compiler built without one (the path printed before it may hold a drive's colon).
odin_hash :: proc(version: string) -> string {
	word := version[strings.last_index_any(version, " \t") + 1:]
	colon := strings.last_index_byte(word, ':')
	return colon < 0 ? "" : word[colon + 1:]
}

// Compared as prefixes, since the hash's length depends on the clone the compiler was built from
// (an Odin built from source at the pinned commit matches too). An empty or short hash never
// matches: against the pin it could be any commit.
odin_hash_match :: proc(a, b: string) -> bool {
	return len(a) >= 7 && len(b) >= 7 && (strings.has_prefix(a, b) || strings.has_prefix(b, a))
}

// ---- processes ----

// Prints the command the way `set -x` would, so a failure shows what ran.
echo :: proc(cmd: []string) {
	b := strings.builder_make()
	strings.write_string(&b, "+")
	for a in cmd {
		strings.write_byte(&b, ' ')
		if strings.contains_any(a, " \"") {
			fmt.sbprintf(&b, "%q", a)
		} else {
			strings.write_string(&b, a)
		}
	}
	fmt.println(strings.to_string(b))
}

// Runs a command with the console attached and waits; a non-zero exit ends the build with it.
run :: proc(cmd: ..string) {
	if code, ok := run_wait(cmd); !ok do os.exit(code)
}

// `run`, but a failure is reported by the result instead of ending the build.
try_run :: proc(cmd: ..string) -> bool {
	_, ok := run_wait(cmd)
	return ok
}

run_wait :: proc(cmd: []string) -> (code: int, ok: bool) {
	echo(cmd)
	// nil stdio would discard the child's output; the standard handles are inherited.
	p, err := os.process_start({command = cmd, stdin = os.stdin, stdout = os.stdout, stderr = os.stderr})
	if err != nil do fail("cannot run %s: %v", cmd[0], err)
	state, werr := os.process_wait(p)
	if werr != nil do fail("waiting for %s: %v", cmd[0], werr)
	if state.exit_code != 0 { // `success` is always true on Windows
		fmt.eprintfln("nvbuild: %s exited with %d", cmd[0], state.exit_code)
		return state.exit_code, false
	}
	return 0, true
}

// Runs a command with its output captured; `ok` is false when it is missing or fails, which is
// the normal answer for the probes (pkg-config --exists, adb get-state, ..).
capture :: proc(cmd: ..string) -> (stdout: string, ok: bool) {
	echo(cmd)
	return capture_quiet(..cmd)
}

// `capture` without the echo, for a probe that runs once per file.
capture_quiet :: proc(cmd: ..string) -> (stdout: string, ok: bool) {
	state, out, _, err := os.process_exec({command = cmd}, context.allocator)
	if err != nil do return "", false
	return strings.trim_space(string(out)), state.exit_code == 0
}

// Starts a process and forgets it (the emulator): its output is discarded and it is never waited for.
spawn :: proc(cmd: ..string) {
	echo(cmd)
	if _, err := os.process_start({command = cmd}); err != nil do fail("cannot run %s: %v", cmd[0], err)
}

// ---- shared build steps ----

exe :: proc(name: string) -> string {
	return ODIN_OS == .Windows ? strings.concatenate({name, ".exe"}) : name
}

opt_flag :: proc(opt: Options) -> string {
	return opt.release ? "-o:speed" : "-debug"
}

// `odin build app` with the optimization flag, the platform's extra flags and the output path.
odin_build :: proc(opt: Options, out: string, extra: ..string) {
	cmd := make([dynamic]string)
	append(&cmd, "odin", "build", "app", opt_flag(opt))
	append(&cmd, ..extra)
	append(&cmd, strings.concatenate({"-out:", out}))
	run(..cmd[:])
}

// A fresh copy of app/assets in `dir`: bitmap_from_file resolves relative paths against it.
copy_assets :: proc(dir: string) {
	dst := path(dir, "assets")
	os.remove_all(dst)
	if err := os.copy_directory_all(dst, "app/assets"); err != nil do fail("cannot copy app/assets to %s: %v", dst, err)
}

mkdir :: proc(dir: string) {
	if os.is_directory(dir) do return // make_directory_all reports an existing path as .Exist
	if err := os.make_directory_all(dir); err != nil do fail("cannot create %s: %v", dir, err)
}

abs :: proc(p: string) -> string {
	a, err := os.get_absolute_path(p, context.allocator)
	if err != nil do fail("cannot resolve %s: %v", p, err)
	return a
}

path :: proc(elems: ..string) -> string {
	p, _ := os.join_path(elems, context.allocator)
	return p
}

// ---- check ----

// The targets `check` covers per platform. iOS is two: the simulator and the device are separate
// subtargets, and `#+build darwin:ios` (not in Odin's docs, see CLAUDE.md) has to pick the iOS
// backend for both. The web's are also its build's.
target_flags := [Platform][][]string{
	.host    = {},
	.windows = {{"-target:windows_amd64"}},
	.macos   = {{"-target:darwin_arm64"}},
	.ios     = {{"-target:darwin_arm64", "-subtarget:iphonesimulator"}, {"-target:darwin_arm64", "-subtarget:iphone"}},
	.android = {{"-target:linux_arm64", "-subtarget:android"}},
	// GTK 4 and 3 (gtk.odin's NV_GTK), the second also for the arm64 kiosk boards that only ship GTK 3.
	.linux   = {{"-target:linux_amd64"}, {"-target:linux_amd64", "-define:NV_GTK=3"}, {"-target:linux_arm64", "-define:NV_GTK=3"}},
	// Without strconv's fast float formatting and its table (about 13 KB brotli); same output.
	.web     = {{"-target:js_wasm32", "-define:STRCONV_FAST_FLOAT=false"}},
	.all     = {},
}

// Type-checks nv, app and app/tests with -vet and -strict-style for the platform, or for every one with `all`,
// which also checks the two host programs; failures are listed at the end. An Android check only
// needs the ODIN_ANDROID_* variables to be set, not a real SDK. The web app is linked too, and
// fails when its wasm carries core:fmt.
check :: proc(opt: Options) {
	CHECK_WASM :: "build/check/app.wasm"
	platforms: []Platform = {opt.platform}
	if opt.platform == .all do platforms = {.windows, .macos, .ios, .android, .linux, .web}
	failed := make([dynamic]string)
	for p in platforms {
		if p == .android {
			if a, ok := android_env(false); ok do android_export(a)
			else do for key in ([]string{"ODIN_ANDROID_SDK", "ODIN_ANDROID_NDK", "ODIN_ANDROID_NDK_TOOLCHAIN"}) {
				if _, set := os.lookup_env(key, context.allocator); !set do os.set_env(key, "x")
			}
		}
		// `odin check` refuses a Windows target off Windows (it wants -windows-sdk-root, which only
		// `build` takes), so there an object build against an empty SDK root stands in: it type-checks
		// the same way and never links.
		cross_windows := p == .windows && ODIN_OS != .Windows
		if cross_windows do mkdir("build/check/winsdk")
		for flags in target_flags[p] {
			// app/tests: the app's widget tests, not for the web (core:testing does not build there).
			for pkg in ([]string{"nv", "app", "app/tests"}) {
				if pkg == "app/tests" && p == .web do continue
				cmd := make([dynamic]string)
				web_app := p == .web && pkg == "app"
				if cross_windows {
					obj, _ := strings.replace_all(pkg, "/", "_")
					append(&cmd, "odin", "build", pkg, "-vet", "-strict-style", "-build-mode:obj",
						"-windows-sdk-root:build/check/winsdk", fmt.tprintf("-out:build/check/%s.obj", obj))
				} else if web_app {
					mkdir("build/check")
					append(&cmd, "odin", "build", pkg, "-vet", "-strict-style", "-out:" + CHECK_WASM)
				} else {
					append(&cmd, "odin", "check", pkg, "-vet", "-strict-style")
				}
				if pkg != "app" do append(&cmd, "-no-entry-point")
				append(&cmd, ..flags)
				if !try_run(..cmd[:]) do append(&failed, fmt.tprintf("%s for %s", pkg, strings.join(flags, " ")))
				else if web_app && wasm_links_core_fmt(CHECK_WASM) {
					append(&failed, "app for the web: its wasm links core:fmt (files that build for js import nv/fmt and nv/log)")
				}
			}
		}
	}
	if opt.platform == .all {
		for pkg in ([]string{"tools/nvbuild", "android/jnigen"}) {
			if !try_run("odin", "check", pkg, "-vet", "-strict-style") do append(&failed, pkg)
		}
	}
	if len(failed) > 0 do fail("check failed: %s", strings.join(failed[:], ", "))
}

// ---- test ----

// Builds and runs the core's tests (nv/*_test.odin, against the mock backend in mock_test.odin) on
// this host, on one thread since the core is package globals, nv/fmt's (its web printing
// against core:fmt), then the app's widget tests
// (app/tests, in nv's headless tester, which locks per test, so on the runner's threads); a
// leak fails its test. The binaries go under build/<host>/ (odin deletes them after the run), not
// into the cwd as `nv`. g_backend still binds this host's backend, so Linux links it the way
// `build` does.
test :: proc(opt: Options) {
	host := host_platform()
	if opt.platform != host do fail("test runs on this host only, not for %v", opt.platform)
	out := host == .linux ? linux_out(opt.gtk) : path("build", fmt.tprint(host))
	mkdir(out)
	Suite :: struct { pkg, bin: string, one_thread: bool }
	for suite in ([]Suite{{"nv", "nv_test", true}, {"nv/fmt", "nv_fmt_test", false}, {"app/tests", "app_test", false}}) {
		cmd := make([dynamic]string)
		append(&cmd, "odin", "test", suite.pkg, opt_flag(opt), "-vet", "-strict-style", "-define:ODIN_TEST_FAIL_ON_BAD_MEMORY=true",
			strings.concatenate({"-out:", exe(path(out, suite.bin))}))
		if suite.one_thread do append(&cmd, "-define:ODIN_TEST_THREADS=1")
		if host == .linux do append(&cmd, ..linux_flags(opt.gtk))
		run(..cmd[:])
	}
}

// ---- ci ----

// What has to pass before a push (there is no hosted CI): the check of every platform, then the
// core's tests on this host; on Linux against GTK 4, and against GTK 3 too when it is installed.
ci :: proc(opt: Options) {
	opt := opt
	opt.platform = .all
	check(opt)
	opt.platform = host_platform()
	opt.gtk = 4
	test(opt)
	if opt.platform == .linux {
		if linux_has_gtk3() {
			opt.gtk = 3
			test(opt)
		} else {
			fmt.println("nvbuild: no libgtk-3.so.0 here: skipping the GTK 3 tests")
		}
	}
}

// ---- clean ----

clean :: proc(opt: Options) {
	dir := opt.platform == .all ? "build" : path("build", fmt.tprint(opt.platform))
	fmt.printfln("+ remove %s", dir)
	if err := os.remove_all(dir); err != nil && err != os.General_Error.Not_Exist {
		fail("cannot remove %s: %v (is the app still running?)", dir, err)
	}
}
