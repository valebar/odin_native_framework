package nvbuild

// Linux: links against GTK 4 (or GTK 3 with --gtk=3), libcurl and the font libraries. `-lgtk-4`
// and the others need an unversioned .so, which only the -dev packages install; without one, the
// runtime library from `ldconfig -p` is symlinked into build/linux/libs for the linker.

import "core:os"
import "core:strings"

Runtime_Lib :: struct { pkg, lib, soname: string } // pkg-config name, -l name, runtime soname

RUNTIME_LIBS :: [?]Runtime_Lib{
	{"libcurl", "curl", "libcurl.so.4"},
	// Loaded fonts (font_linux.odin) go through fontconfig and Pango, which GTK itself depends on.
	{"pango", "pango-1.0", "libpango-1.0.so.0"},
	{"pangocairo", "pangocairo-1.0", "libpangocairo-1.0.so.0"},
	{"pangoft2", "pangoft2-1.0", "libpangoft2-1.0.so.0"},
	{"fontconfig", "fontconfig", "libfontconfig.so.1"},
}

RUNTIME_LIBS_GTK4 :: [?]Runtime_Lib{
	{"gtk4", "gtk-4", "libgtk-4.so.1"},
}

// GTK 3's GDK is a library of its own, and its images decode through gdk-pixbuf.
RUNTIME_LIBS_GTK3 :: [?]Runtime_Lib{
	{"gtk+-3.0", "gtk-3", "libgtk-3.so.0"},
	{"gdk-3.0", "gdk-3", "libgdk-3.so.0"},
	{"gdk-pixbuf-2.0", "gdk_pixbuf-2.0", "libgdk_pixbuf-2.0.so.0"},
}

link_runtime :: proc(libs_dir: string, r: Runtime_Lib) {
	if _, ok := capture("pkg-config", "--exists", r.pkg); ok do return
	link := path(libs_dir, strings.concatenate({"lib", r.lib, ".so"}))
	if os.exists(link) do return
	if target, ok := ldconfig_lookup(r.soname); ok {
		if err := os.symlink(target, link); err != nil do fail("cannot link %s: %v", link, err)
		return
	}
	fail("%s not found: install %s", r.soname, r.pkg)
}

// The path `ldconfig -p` gives for a soname. Its lines:
// "\tlibgtk-4.so.1 (libc6,x86-64) => /usr/lib/libgtk-4.so.1"
ldconfig_lookup :: proc(soname: string) -> (string, bool) {
	out, _ := capture_quiet("ldconfig", "-p")
	for line in strings.split_lines_iterator(&out) {
		f := strings.fields(line)
		if len(f) >= 2 && f[0] == soname do return f[len(f) - 1], true
	}
	return "", false
}

linux_has_gtk3 :: proc() -> bool {
	_, ok := ldconfig_lookup("libgtk-3.so.0")
	return ok
}

// The build's directory: build/linux for GTK 4, build/linux/gtk3 for GTK 3 (so `clean` removes
// both, and they share build/linux/libs).
linux_out :: proc(gtk: int) -> string {
	return gtk == 3 ? "build/linux/gtk3" : "build/linux"
}

// The flags `odin build` / `odin test` need for a GTK version: the define for GTK 3, and the
// linker flag for build/linux/libs, after linking into it every runtime library whose -dev
// package is missing (the app and the test binary both link the GTK backend).
linux_flags :: proc(gtk: int) -> []string {
	LIBS :: "build/linux/libs"
	mkdir(LIBS)
	for r in RUNTIME_LIBS do link_runtime(LIBS, r)
	if gtk == 3 {
		for r in RUNTIME_LIBS_GTK3 do link_runtime(LIBS, r)
	} else {
		for r in RUNTIME_LIBS_GTK4 do link_runtime(LIBS, r)
	}
	flags := make([dynamic]string)
	if gtk == 3 do append(&flags, "-define:NV_GTK=3")
	append(&flags, strings.concatenate({"-extra-linker-flags:-L", abs(LIBS)}))
	return flags[:]
}

build_linux :: proc(opt: Options) {
	out := linux_out(opt.gtk)
	mkdir(out)
	odin_build(opt, path(out, "example"), ..linux_flags(opt.gtk))
	copy_assets(out)
	if !opt.no_run do run(abs(path(out, "example")))
}
