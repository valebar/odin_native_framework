#+build js
#+private
package nv

// Web app backend. The page (index.html) has #nv-app; _run fills it with the bar (back button,
// menu button, the top page's leading view, title, actions) over the page host, then builds the root page at
// once, since the DOM exists before the wasm starts. `run` returns, and so does main: the app lives
// on events, like Android's (nv.js never calls the runtime's _end). Assets were all fetched by
// nv.js before the wasm started, so _asset_read is synchronous like everywhere else.

@(private)
_run :: proc() {
	g_web.ctx = context
	g_web.app = js_app()
	if js_semantics() { // before any canvas: they record from their creation
		automation_enable()
		g_web.semantics = true
	}

	bar := js_create("header", "nv-bar")
	back := web_icon_button(WEB_ICON_BACK, "Back")
	js_listen(back, .Back, nil, 0)
	js_hidden(back, true)
	menu := web_icon_button(i32(Icon.Menu), "Menu")
	js_listen(menu, .Menu, nil, 0)
	js_hidden(menu, true)
	start := js_create("div", "nv-bar-start")
	leading := js_create("div", "nv-bar-leading")
	title := js_create("div", "nv-bar-title")
	actions := js_create("div", "nv-bar-actions")
	trailing := js_create("div", "nv-bar-trailing") // first in the actions: the buttons append after it
	js_append(actions, trailing)
	js_append(start, back)
	js_append(start, menu)
	js_append(start, leading)
	js_append(bar, start)
	js_append(bar, title)
	js_append(bar, actions)
	g_web.leading = leading
	g_web.trailing = trailing
	pages := js_create("main", "nv-pages")
	js_append(g_web.app, bar)
	js_append(g_web.app, pages)
	g_web.bar, g_web.back, g_web.menu, g_web.title, g_web.actions, g_web.pages = bar, back, menu, title, actions, pages
	js_observe_size(pages) // the pages are laid out once it reports their size, before the first paint

	callback_enter()
	defer callback_exit()
	theme_start()
	nav_show_root()
}

// A bar button with an icon and a tooltip; not scoped (the caller releases it).
@(private)
web_icon_button :: proc(icon: i32, label: string) -> Web_Id {
	b := js_create("button", "nv-icon-btn")
	js_attr(b, "type", "button")
	js_attr(b, "title", label)
	js_attr(b, "aria-label", label)
	js_icon(b, icon)
	return b
}

// A relative path names a file under app/assets; there is no file system to read anything else.
@(private)
_asset_read :: proc(path: string, allocator := context.allocator) -> []u8 {
	n := js_asset_size(path)
	if n < 0 do return nil
	buf := make([]u8, n, allocator)
	js_asset_copy(path, buf)
	return buf
}

// fetch() in nv.js; the bytes come back through nv_web_fetched. A cross-origin URL needs CORS
// headers (Access-Control-Allow-Origin) to be readable, as for any fetch.
// An image (bitmap_fetch) through an <img>, which needs no CORS headers; http_get's bytes through
// fetch(), which does.
@(private)
_fetch_start :: proc(f: ^Fetch) {
	if f.on_done == nil do js_fetch_image(f.url, f)
	else do js_fetch(f.url, f, i32(f.timeout_ms), f.method, f.headers, f.body, b32(f.cookies))
}

@(private)
_open_url :: proc(url: string) -> bool {
	return bool(js_open_url(url))
}

@(private)
_open_settings :: proc(actions: []string) -> bool {
	return false
}

// navigator.clipboard (a secure context: https or localhost), false without it; its refusal comes
// later and is dropped.
@(private)
_clipboard_set :: proc(text: string) -> bool {
	return bool(js_clipboard_set(text))
}

@(private)
_immersive_changed :: proc() {}

// A page doesn't quit.
@(private)
_quit :: proc() {}
