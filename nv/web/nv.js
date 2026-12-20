"use strict";

// The DOM side of nv's web backend (nv/*_web.odin): the "nv" import module that app.wasm calls,
// and the loader that starts it (nv.start, from index.html). Like the other backends' native
// toolkits, the DOM does the work: Odin creates elements, styles them and appends them, and CSS
// (nv.css) lays them out. Elements travel to Odin as small integer ids (nv.View) into `els`; the
// creator releases an id, which also takes the element out of the document. Events come back
// through the wasm's exports (nv_web_*), which restore the Odin context and bracket the callback.
// The Odin runtime's own imports (odin_env: stdout, time, math) come from odin.js, copied from the
// compiler that built app.wasm.
(function () {

// Web_Event in web.odin.
const EV = {
	BUTTON: 0, INPUT_CHANGE: 1, INPUT_SUBMIT: 2, ACTION: 3, BACK: 4, MENU: 5, FAB: 6, SCRIM: 7,
	TAB: 8, LIST_SELECT: 9, THEME: 10, DIALOG_SCRIM: 11, TOGGLE: 12, SELECT: 13, SLIDER: 14, SEGMENT: 15,
	MENU_PICK: 16, TAP: 17,
};

const PULL_SLOP = 8; // CSS pixels a pull goes down before it shows
const V_PASS = 0, V_WATCH = 1, V_SWALLOW = 2, V_TAKE = 3, V_HELD = 4; // Press_Verdict

let mem = null; // odin.WasmMemoryInterface
let ex = null;  // the wasm's exports
const enc = new TextEncoder();
const utf8 = new TextDecoder(); // one for every string: odin.js's loadString makes one each
const S = (p, n) => utf8.decode(mem.loadBytesUnshared(p, n));
// `s` into Odin's buffer if it fits; its length in bytes.
const putS = (s, bp, bn) => {
	const b = enc.encode(s);
	if (b.length <= bn) mem.loadBytes(bp, b.length).set(b);
	return b.length;
};

// ---- elements ----

const els = [null]; // id -> element; 0 is nil
const keptScroll = new WeakMap(); // a Scroll's scrollTop while it is under a hidden view (js_hidden)
const freeIds = [];

function put(el) {
	const id = freeIds.length > 0 ? freeIds.pop() : els.length;
	els[id] = el;
	return id;
}

// An element the app made (in its own JS) for nv.native_create: its id, the Native's view. nv places
// it like its own (absolute inline, so a library's CSS can't move it) and removes it with the scope.
function adopt(el) {
	el.style.position = "absolute";
	return put(el);
}

function release(id) {
	const el = els[id];
	if (!el) return;
	if (el.nvCanvas) canvasDispose(el.nvCanvas);
	if (el.nvList) listDispose(el.nvList);
	el.remove();
	els[id] = null;
	freeIds.push(id);
}

const css = (argb) => {
	argb >>>= 0;
	return `rgba(${(argb >>> 16) & 255}, ${(argb >>> 8) & 255}, ${argb & 255}, ${((argb >>> 24) / 255).toFixed(3)})`;
};

// Material icons (Apache 2.0), by nv.Icon; the one after the last Icon (23) is the back arrow.
const ICONS = [
	"",
	"M19 13h-6v6h-2v-6H5v-2h6V5h2v6h6v2z",
	"M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zM20.71 7.04a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.83-1.83z",
	"M6 19c0 1.1.9 2 2 2h8c1.1 0 2-.9 2-2V7H6v12zM19 4h-3.5l-1-1h-5l-1 1H5v2h14V4z",
	"M15.5 14h-.79l-.28-.27A6.47 6.47 0 0 0 16 9.5 6.5 6.5 0 1 0 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z",
	"M18 16.08c-.76 0-1.44.3-1.96.77L8.91 12.7c.05-.23.09-.46.09-.7s-.04-.47-.09-.7l7.05-4.11A2.99 2.99 0 0 0 21 5a3 3 0 1 0-5.91.7L8.04 9.81A2.99 2.99 0 0 0 3 12a3 3 0 0 0 5.04 2.19l7.12 4.16c-.05.21-.08.43-.08.65a2.92 2.92 0 1 0 2.92-2.92z",
	"M19.14 12.94c.04-.3.06-.61.06-.94 0-.32-.02-.64-.07-.94l2.03-1.58a.49.49 0 0 0 .12-.61l-1.92-3.32a.49.49 0 0 0-.59-.22l-2.39.96c-.5-.38-1.03-.7-1.62-.94l-.36-2.54a.48.48 0 0 0-.48-.41h-3.84a.47.47 0 0 0-.47.41l-.36 2.54c-.59.24-1.13.57-1.62.94l-2.39-.96a.48.48 0 0 0-.59.22L2.74 8.87a.47.47 0 0 0 .12.61l2.03 1.58c-.05.3-.09.63-.09.94s.02.64.07.94l-2.03 1.58a.49.49 0 0 0-.12.61l1.92 3.32c.12.22.37.29.59.22l2.39-.96c.5.38 1.03.7 1.62.94l.36 2.54c.05.24.24.41.48.41h3.84c.24 0 .44-.17.47-.41l.36-2.54c.59-.24 1.13-.56 1.62-.94l2.39.96c.22.08.47 0 .59-.22l1.92-3.32a.48.48 0 0 0-.12-.61l-2.01-1.58zM12 15.6a3.6 3.6 0 1 1 0-7.2 3.6 3.6 0 0 1 0 7.2z",
	"M17.65 6.35A7.96 7.96 0 0 0 12 4a8 8 0 1 0 7.73 10h-2.08A6 6 0 1 1 12 6c1.66 0 3.14.69 4.22 1.78L13 11h7V4l-2.35 2.35z",
	"M9 16.17 4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z",
	"M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm1 15h-2v-6h2v6zm0-8h-2V7h2v2z",
	"M12 8a2 2 0 1 0 0-4 2 2 0 0 0 0 4zm0 2a2 2 0 1 0 0 4 2 2 0 0 0 0-4zm0 6a2 2 0 1 0 0 4 2 2 0 0 0 0-4z",
	"M19 6.41 17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z",
	"M3 18h18v-2H3v2zm0-5h18v-2H3v2zm0-7v2h18V6H3z",
	"M10 20v-6h4v6h5v-8h3L12 3 2 12h3v8z",
	"M12 17.27 18.18 21l-1.64-7.03L22 9.24l-7.19-.61L12 2 9.19 8.63 2 9.24l5.46 4.73L5.82 21z",
	"M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zm0 2c-2.67 0-8 1.34-8 4v2h16v-2c0-2.66-5.33-4-8-4z",
	"M8.4 18.2c.38.5.6 1.12.6 1.8 0 1.66-1.34 3-3 3s-3-1.34-3-3 1.34-3 3-3c.44 0 .85.09 1.23.26l1.41-1.77c-.92-1.03-1.29-2.39-1.09-3.69l-2.03-.68C4.98 11.95 4.06 12.5 3 12.5c-1.66 0-3-1.34-3-3s1.34-3 3-3 3 1.34 3 3c0 .07 0 .14-.01.21l2.03.68c.64-1.21 1.82-2.09 3.22-2.32V5.91C9.96 5.57 9 4.4 9 3c0-1.66 1.34-3 3-3s3 1.34 3 3c0 1.4-.96 2.57-2.25 2.91v2.16c1.4.23 2.58 1.11 3.22 2.32l2.03-.68c-.01-.07-.01-.14-.01-.21 0-1.66 1.34-3 3-3s3 1.34 3 3-1.34 3-3 3c-1.06 0-1.98-.55-2.52-1.37l-2.03.68c.2 1.29-.16 2.65-1.09 3.69l1.41 1.77c.38-.17.79-.26 1.23-.26 1.66 0 3 1.34 3 3s-1.34 3-3 3-3-1.34-3-3c0-.68.22-1.3.6-1.8l-1.41-1.77c-1.35.75-3.01.76-4.37 0L8.4 18.2z",
	"M15 12c2.21 0 4-1.79 4-4s-1.79-4-4-4-4 1.79-4 4 1.79 4 4 4zm-9-2V7H4v3H1v2h3v3h2v-3h3v-2H6zm9 4c-2.67 0-8 1.34-8 4v2h16v-2c0-2.66-5.33-4-8-4z",
	"M12 1 3 5v6c0 5.55 3.84 10.74 9 12 5.16-1.26 9-6.45 9-12V5l-9-4zm0 10.99h7c-.53 4.12-3.28 7.79-7 8.94V12H5V6.3l7-3.11v8.8z",
	"M9 11H7v2h2v-2zm4 0h-2v2h2v-2zm4 0h-2v2h2v-2zm2-7h-1V2h-2v2H8V2H6v2H5c-1.11 0-1.99.9-1.99 2L3 20a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V6c0-1.1-.9-2-2-2zm0 16H5V9h14v11z",
	"M23 12l-2.44-2.79.34-3.69-3.61-.82-1.89-3.2L12 2.96 8.6 1.5 6.71 4.69 3.1 5.5l.34 3.7L1 12l2.44 2.79-.34 3.7 3.61.82L8.6 22.5l3.4-1.47 3.4 1.46 1.89-3.19 3.61-.82-.34-3.69L23 12zm-12.91 4.72-3.8-3.81 1.48-1.48 2.32 2.33 5.85-5.87 1.48 1.48-7.33 7.35z",
	"M19 9h-4V3H9v6H5l7 7 7-7zM5 18v2h14v-2H5z",
	"M11 18h2v-2h-2v2zm1-16C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm0 18c-4.41 0-8-3.59-8-8s3.59-8 8-8 8 3.59 8 8-3.59 8-8 8zm0-14c-2.21 0-4 1.79-4 4h2c0-1.1.9-2 2-2s2 .9 2 2c0 2-3 1.75-3 5h2c0-2.25 3-2.5 3-5 0-2.21-1.79-4-4-4z",
	"M16 1H4c-1.1 0-2 .9-2 2v14h2V3h12V1zm3 4H8c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h11c1.1 0 2-.9 2-2V7c0-1.1-.9-2-2-2zm0 16H8V7h11v14z",
	"M9 16h6v-6h4l-7-7-7 7h4zm-4 2h14v2H5z",
	"M17 3H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h14c1.1 0 2-.9 2-2V7l-4-4zm-5 16c-1.66 0-3-1.34-3-3s1.34-3 3-3 3 1.34 3 3-1.34 3-3 3zm3-10H5V5h10v4z",
	"M6.99 11 3 15l3.99 4v-3H14v-2H6.99v-3zM21 9l-3.99-4v3H10v2h7.01v3L21 9z",
	"M13 3c-4.97 0-9 4.03-9 9H1l4 4 4-4H6c0-3.86 3.14-7 7-7s7 3.14 7 7-3.14 7-7 7c-1.9 0-3.62-.76-4.88-1.99L6.7 18.42C8.32 20.01 10.55 21 13 21c4.97 0 9-4.03 9-9s-4.03-9-9-9zm2 8v-1c0-1.1-.9-2-2-2s-2 .9-2 2v1c-.55 0-1 .45-1 1v3c0 .55.45 1 1 1h4c.55 0 1-.45 1-1v-3c0-.55-.45-1-1-1zm-1 0h-2v-1c0-.55.45-1 1-1s1 .45 1 1v1z",
	"M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z",
];

function iconSvg(i) {
	const NS = "http://www.w3.org/2000/svg";
	const svg = document.createElementNS(NS, "svg");
	svg.setAttribute("viewBox", "0 0 24 24");
	svg.setAttribute("aria-hidden", "true");
	const path = document.createElementNS(NS, "path");
	path.setAttribute("d", ICONS[i] || "");
	svg.append(path);
	return svg;
}

function event(kind, h, arg) {
	ex.nv_web_event(kind, h, arg);
}

// ---- history: the browser's Back pops a page, or goes to the app's entry before ----

// The page depth of each entry nv made since the page loaded, by its history.state.nv: a pushed
// page gets one a level, url_set's push one at the page's. `hi` is the current one; `hexpect`
// counts the popstate events of nv's own history.go, which are not the user's.
const hdepth = [0];
let hi = 0, hexpect = 0;

// A new entry after the current one (those Forward had go); url undefined: the address stays.
function historyPush(d, url) {
	hdepth.length = ++hi;
	hdepth.push(d);
	history.pushState({nv: hi}, "", url);
}

// To nv's entry `j`, as nv's own move (its popstate is swallowed).
function historyGo(j) {
	if (j === hi) return;
	hexpect++;
	history.go(j - hi);
	hi = j;
}

function historySync(depth) {
	const d = hdepth[hi];
	if (depth > d) {
		for (let n = d + 1; n <= depth; n++) historyPush(n);
	} else if (depth < d) {
		let j = hi;
		while (j > 0 && hdepth[j] > depth) j--;
		historyGo(j);
	}
}

function onPopState(e) {
	if (hexpect > 0) { hexpect--; return; }
	const from = hi;
	hi = e.state && e.state.nv < hdepth.length ? e.state.nv : 0;
	const to = hdepth[hi];
	// One Back per page left behind; a Back that pops nothing (a modal dialog, an open drawer)
	// stops it, and the entries are put back to match the stack.
	for (let depth = ex.nv_web_depth(); depth > to; ) {
		event(EV.BACK, 0, 0);
		const after = ex.nv_web_depth();
		if (after >= depth) break;
		depth = after;
	}
	const depth = ex.nv_web_depth();
	// `was`: the top page's entry before. A move between its entries goes to the app, unless a
	// modal dialog or drawer takes it; one past it (Forward to a page that is gone) is undone.
	let was = from;
	while (was > 0 && hdepth[was] > depth) was--;
	if (to === depth ? hi !== was && !ex.nv_web_url() : to > depth) historyGo(was);
	historySync(ex.nv_web_depth()); // the handler may have pushed or popped
}

// ---- Layout: the core places every view (node.odin) ----

// A view's natural size: its CSS size, else its max-content box (unbounded by its parent), measured
// in #nv-app (for the font and the classes) when it is not in the document yet. With `width`, the
// box at that width instead (a wrapping label's lines broken there).
let measureHost = null;
function measure(el, width) {
	let top = null;
	if (!el.isConnected) {
		if (!measureHost) {
			measureHost = document.createElement("div");
			measureHost.style.cssText = "position: absolute; left: 0; top: 0; visibility: hidden; pointer-events: none";
			document.getElementById("nv-app").append(measureHost);
		}
		for (top = el; top.parentElement; top = top.parentElement);
		measureHost.append(top);
	}
	const s = el.style, w = s.width, h = s.height, mw = s.minWidth;
	s.height = "";
	s.width = width === undefined ? "" : `${width}px`;
	s.minWidth = width === undefined ? "max-content" : "";
	const r = el.getBoundingClientRect();
	s.width = w;
	s.height = h;
	s.minWidth = mw;
	if (top) top.remove();
	return r;
}

// ---- lists: a virtualized scroller with recycled rows ----

const resizeObserver = new ResizeObserver((entries) => {
	for (const e of entries) {
		const t = e.target;
		if (t.nvList) listRender(t.nvList);
		if (t.nvCanvas) canvasResized(t.nvCanvas, e);
	}
});

function listCreate(h, rowH) {
	const root = document.createElement("div");
	root.className = "nv-list";
	const spacer = document.createElement("div");
	spacer.className = "nv-list-spacer";
	root.append(spacer);
	const l = {h, root, spacer, rowH, count: 0, sel: -1, shown: new Map(), pool: [], alive: true};
	root.nvList = l;
	root.addEventListener("scroll", () => listRender(l), {passive: true});
	root.addEventListener("click", (e) => {
		const cell = e.target.closest(".nv-cell");
		if (!cell || !root.contains(cell)) return;
		const i = Number(cell.dataset.i);
		listSelect(l, i);
		event(EV.LIST_SELECT, l.h, i);
	});
	resizeObserver.observe(root);
	return put(root);
}

function listDispose(l) {
	l.alive = false;
	resizeObserver.unobserve(l.root);
	for (const c of [...l.shown.values(), ...l.pool]) { els[c.title] = null; els[c.sub] = null; freeIds.push(c.title, c.sub); }
	l.shown.clear();
	l.pool = [];
}

function listSelect(l, i) {
	l.sel = i;
	for (const [j, c] of l.shown) c.el.classList.toggle("nv-selected", j === i);
}

function listCount(l, n) {
	l.count = n;
	l.spacer.style.height = `${n * l.rowH}px`;
	if (l.sel >= n) l.sel = -1;
	for (const c of l.shown.values()) { c.el.remove(); l.pool.push(c); }
	l.shown.clear();
	listRender(l);
}

function listRender(l) {
	if (!l.alive) return;
	const top = l.root.scrollTop, height = l.root.clientHeight;
	const first = Math.max(0, Math.floor(top / l.rowH) - 2);
	const end = Math.min(l.count, Math.ceil((top + height) / l.rowH) + 2);
	for (const [i, c] of l.shown) {
		if (i < first || i >= end) { c.el.remove(); l.shown.delete(i); l.pool.push(c); }
	}
	for (let i = first; i < end; i++) {
		if (l.shown.has(i)) continue;
		let c = l.pool.pop();
		const fresh = !c;
		if (fresh) {
			const el = document.createElement("div");
			el.className = "nv-cell";
			el.style.height = `${l.rowH}px`;
			const t = document.createElement("div"), s = document.createElement("div");
			t.className = "nv-cell-title";
			s.className = "nv-cell-sub";
			el.append(t, s);
			c = {el, title: put(t), sub: put(s)};
		}
		c.el.dataset.i = i;
		c.el.style.transform = `translateY(${i * l.rowH}px)`;
		c.el.classList.toggle("nv-selected", i === l.sel);
		l.root.append(c.el);
		l.shown.set(i, c);
		ex.nv_web_list_bind(l.h, i, c.title, c.sub, fresh);
	}
}

// ---- canvases ----

const SCROLL_LINE = 40; // nv.SCROLL_LINE: points per wheel notch

// A pointer event's point in element el's box.
const elPoint = (el, e) => { const r = el.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };

// A font's CSS family: its FontFace (js_font_add) before the system's; 0 = the system font.
const fontFamily = (font) => (font ? `"nv-font-${font}", ${SYSTEM_FONT}` : SYSTEM_FONT);

// Sets the text font on canvas state s's context; its line box ({ascent, height}), measured once per
// font (the cache is cleared when a loaded face arrives).
function textFont(s, size, weight, italic, font) {
	const family = fontFamily(font);
	const f = `${italic ? "italic " : ""}${weight} ${size}px ${family}`;
	if (s.font !== f) { s.font = f; s.ctx.font = f; }
	let box = s.ascent.get(f);
	if (box === undefined) {
		const m = s.ctx.measureText("Hg");
		box = {ascent: m.fontBoundingBoxAscent, height: m.fontBoundingBoxAscent + m.fontBoundingBoxDescent};
		s.ascent.set(f, box);
	}
	return box;
}

// Sets the letter spacing (px) on s's context; false where the browser has no canvas letterSpacing,
// then the callers space the characters themselves.
function textSpacing(s, ls) {
	if (!("letterSpacing" in s.ctx)) return ls === 0;
	if (s.spacing !== ls) { s.spacing = ls; s.ctx.letterSpacing = `${ls}px`; }
	return true;
}

// fillText, or one character at a time where the context can't space them.
function spacedText(s, t, x, y, ls) {
	if (textSpacing(s, ls)) { s.ctx.fillText(t, x, y); return; }
	for (const ch of t) { s.ctx.fillText(ch, x, y); x += s.ctx.measureText(ch).width + ls; }
}

// The baseline from the line box's top: the font's ascent, scaled with the box for a line height.
function textBaseline(box, line) {
	return line > 0 && box.height > 0 ? box.ascent * line / box.height : box.ascent;
}

// text_size's state outside a draw: a context of its own.
let sizer = null;
function measurer() {
	return cur ?? (sizer ??= {ctx: document.createElement("canvas").getContext("2d"), font: "", ascent: new Map()});
}

const canvases = new Set();
let cur = null; // the canvas being drawn: the draw imports paint on cur.ctx

// nv.Key's values by KeyboardEvent.key.
const KEYS = {ArrowLeft: 0, ArrowRight: 1, ArrowUp: 2, ArrowDown: 3, Escape: 4, Enter: 5, Tab: 6, " ": 7,
	PageUp: 8, PageDown: 9, Home: 10, End: 11};

function canvasCreate(h, keys) {
	const wrap = document.createElement("div");
	wrap.className = "nv-canvas";
	const c = document.createElement("canvas");
	c.width = c.height = 0; // no default 300 × 150 bitmap before the first draw sizes it
	wrap.append(c);
	const s = {h, wrap, c, ctx: c.getContext("2d"), w: 0, ht: 0, dpr: 1, queued: false, drawSoon: false, stale: false, alive: true, down: false, ascent: new Map()};
	wrap.nvCanvas = s;
	canvases.add(s);
	resizeObserver.observe(wrap);
	const pos = (e) => elPoint(c, e);
	// nv.Modifiers' bits: Shift, Ctrl, Alt, Cmd.
	const mods = (e) => (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0);
	// The first pointer down is on_pointer's; two touches make a pinch (on_scale), the scales from
	// their spans against the ones it began with.
	s.touches = new Map();
	s.pinch = null;
	const pinch = () => {
		const [a, b] = [...s.touches.values()];
		return {span: Math.hypot(b[0] - a[0], b[1] - a[1]), spanY: Math.abs(b[1] - a[1]), fx: (a[0] + b[0]) / 2, fy: (a[1] + b[1]) / 2,
			angle: Math.atan2(b[1] - a[1], b[0] - a[0])};
	};
	// The turn adds up the steps between moves (degrees, clockwise on screen: y is down).
	const pinchSend = (kind, e) => {
		const p = pinch(), q = s.pinch;
		const scale = q.span > 0 ? p.span / q.span : 1, vscale = q.spanY > 0 && p.spanY > 0 ? p.spanY / q.spanY : 1;
		let d = p.angle - q.last;
		while (d > Math.PI) d -= 2 * Math.PI;
		while (d < -Math.PI) d += 2 * Math.PI;
		q.turn += d * 180 / Math.PI;
		q.last = p.angle;
		ex.nv_web_scale(s.h, kind, scale, vscale, p.fx, p.fy, mods(e), q.turn);
	};
	// on_key: the wrap takes the focus (tabindex) on a press or canvas_focus; a key on_key took is prevented.
	if (keys) {
		wrap.tabIndex = 0;
		const key = (e, down) => {
			const k = KEYS[e.key];
			if (k !== undefined && !e.isComposing && ex.nv_web_key(s.h, k, down ? 1 : 0, mods(e))) e.preventDefault();
		};
		wrap.addEventListener("keydown", (e) => key(e, true));
		wrap.addEventListener("keyup", (e) => key(e, false));
		wrap.addEventListener("blur", () => ex.nv_web_key_blur(s.h));
		c.addEventListener("pointerdown", () => wrap.focus({preventScroll: true}));
	}
	c.addEventListener("pointerdown", (e) => {
		if (e.button !== 0) return;
		if (e.pointerType === "touch") s.touches.set(e.pointerId, pos(e));
		if (s.down) {
			if (s.touches.size === 2 && !s.pinch) {
				c.setPointerCapture(e.pointerId);
				s.pinch = pinch();
				s.pinch.last = s.pinch.angle;
				s.pinch.turn = 0;
				ex.nv_web_scale(s.h, 0, 1, 1, s.pinch.fx, s.pinch.fy, mods(e), 0);
			}
			return;
		}
		s.down = true;
		s.pid = e.pointerId;
		s.ptouch = e.pointerType === "touch" ? 1 : 0; // a finger's press can long-press a tooltip
		c.setPointerCapture(e.pointerId);
		ex.nv_web_pointer(s.h, 0, ...pos(e), mods(e), s.ptouch);
	});
	c.addEventListener("pointermove", (e) => {
		if (s.touches.has(e.pointerId)) {
			s.touches.set(e.pointerId, pos(e));
			if (s.pinch && s.touches.size === 2) pinchSend(1, e);
		}
		if (e.pointerType === "mouse") ex.nv_web_cursor(s.h, ...pos(e), 1); // the cursor, a held button's too
		if (s.down && e.pointerId === s.pid) ex.nv_web_pointer(s.h, 1, ...pos(e), mods(e), s.ptouch);
		else if (!s.down && e.pointerType === "mouse") ex.nv_web_hover(s.h, ...pos(e), 1); // the tooltips
	});
	c.addEventListener("pointerleave", (e) => {
		if (e.pointerType !== "mouse") return;
		ex.nv_web_hover(s.h, 0, 0, 0);
		ex.nv_web_cursor(s.h, 0, 0, 0);
	});
	// pointerup is Up (2), pointercancel Cancel (3).
	const up = (e, cancel = e.type === "pointercancel") => {
		const touch = s.touches.has(e.pointerId);
		if (s.pinch && touch && s.touches.size === 2) { pinchSend(2, e); s.pinch = null; }
		s.touches.delete(e.pointerId);
		if (!s.down || e.pointerId !== s.pid) return;
		s.down = false;
		ex.nv_web_pointer(s.h, cancel ? 3 : 2, ...pos(e), mods(e), s.ptouch);
	};
	c.addEventListener("pointerup", up);
	c.addEventListener("pointercancel", up);
	// A Scroll's hdrag took the press (el.setPointerCapture): Cancel, as the platforms send it.
	c.addEventListener("lostpointercapture", (e) => { if (s.alive && s.down && e.pointerId === s.pid) up(e, true); });
	// deltaMode: 0 pixels (a touchpad's, though browsers report a mouse wheel in pixels too),
	// 1 lines (SCROLL_LINE points each), 2 pages. Positive is down / right, as on_scroll wants;
	// prevented only when Odin took it (a touchpad's pinch is a wheel with ctrlKey, which would zoom
	// the page).
	c.addEventListener("wheel", (e) => {
		const k = e.deltaMode === 1 ? SCROLL_LINE : e.deltaMode === 2 ? c.clientHeight : 1;
		if (ex.nv_web_scroll(s.h, e.deltaX * k, e.deltaY * k, ...pos(e), e.deltaMode === 0 ? 1 : 0, mods(e))) e.preventDefault();
	}, {passive: false});
	return put(wrap);
}

// The long press's tooltip bubble (tooltip.odin's numbers, Flutter's positionDependentBox), in
// #nv-app over everything; `rect` is the area in the canvas's points.
let tipBubble = null;
function tipBubbleShow(id, tp, tn, x, y, w, h, fill, ink) {
	tipBubbleHide();
	const app = document.getElementById("nv-app"), r = els[id].getBoundingClientRect(), a = app.getBoundingClientRect();
	const W = a.width, H = a.height, margin = 10, offset = 24;
	const b = document.createElement("div");
	b.className = "nv-tip";
	b.textContent = S(tp, tn);
	b.style.background = css(fill);
	b.style.color = css(ink);
	b.style.maxWidth = Math.max(W - 2 * margin, 72) + "px";
	app.append(b);
	const bw = b.offsetWidth, bh = Math.max(b.offsetHeight, 32);
	const tx = r.left - a.left + x + w / 2, ty = r.top - a.top + y + h / 2;
	const below = ty + offset + bh <= H - margin, above = ty - offset - bh >= margin;
	const top = (below === above ? true : below) ? Math.min(ty + offset, H - margin) : Math.max(ty - offset - bh, margin);
	const spare = W - bw;
	const left = spare <= 2 * margin ? spare / 2 : Math.min(Math.max(tx - bw / 2, margin), spare - margin);
	b.style.left = left + "px";
	b.style.top = top + "px";
	tipBubble = b;
}
function tipBubbleHide() {
	if (tipBubble) tipBubble.remove();
	tipBubble = null;
}

function canvasDispose(s) {
	s.alive = false;
	canvases.delete(s);
	resizeObserver.unobserve(s.wrap);
}

function canvasFocus(s) {
	if (s.wrap.isConnected) s.wrap.focus({preventScroll: true});
	else s.focusWanted = true; // canvasResized: once it is in the document
}

function canvasResized(s) {
	if (s.focusWanted && s.wrap.isConnected) { s.focusWanted = false; s.wrap.focus({preventScroll: true}); }
	s.w = s.wrap.clientWidth;
	s.ht = s.wrap.clientHeight;
	canvasDraw(s); // at once, so a resize never shows a stretched frame
}

function canvasRedraw(s) {
	if (s.queued || !s.alive) return;
	s.queued = true;
	requestAnimationFrame(() => { s.queued = false; canvasDraw(s); });
}

// A canvas on a page below the top, in a hidden tab or a hidden view is not drawn (so a spinning
// Progress stops by itself, as on the other platforms); it is drawn once it shows again.
function canvasDraw(s) {
	if (!s.alive) return;
	if (!s.wrap.isConnected || !s.wrap.checkVisibility() || s.w <= 0 || s.ht <= 0) {
		s.stale = true;
		canvasRelease(s); // a detached one too (a page below's bar view): its ResizeObserver redraws it when it is back
		return;
	}
	s.stale = false;
	const dpr = window.devicePixelRatio || 1;
	const bw = Math.round(s.w * dpr), bh = Math.round(s.ht * dpr);
	if (s.c.width !== bw || s.c.height !== bh) { s.c.width = bw; s.c.height = bh; }
	const ctx = s.ctx;
	ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
	ctx.clearRect(0, 0, s.w, s.ht);
	s.fill = s.stroke = s.font = s.lw = s.spacing = undefined; // what the context was last set to
	cur = s;
	try { ex.nv_web_draw(s.h, s.w, s.ht); } finally { cur = null; }
}

// A hidden canvas gives back its bitmap (width × height × 4 bytes, kept while hidden otherwise) and
// is drawn again by redrawStale when it shows, in the animation frame before it is painted.
function canvasRelease(s) {
	if (s.c.width === 0 && s.c.height === 0) return;
	s.c.width = s.c.height = 0;
	s.stale = true;
}

// After a view hid or a page went below: every canvas in the document that no longer shows.
let releaseQueued = false;
function releaseHidden() {
	if (releaseQueued) return;
	releaseQueued = true;
	requestAnimationFrame(() => {
		releaseQueued = false;
		for (const s of canvases) if (s.alive && s.wrap.isConnected && !s.wrap.checkVisibility()) canvasRelease(s);
	});
}

// A released canvas is drawn in a microtask, not the next animation frame: shown from inside a frame
// (an on_draw, an on_layout), it would otherwise paint blank once.
function redrawStale() {
	for (const s of canvases) {
		if (!s.stale) continue;
		if (s.c.width > 0) { canvasRedraw(s); continue; }
		if (s.drawSoon || !s.alive) continue;
		s.drawSoon = true;
		queueMicrotask(() => { s.drawSoon = false; canvasDraw(s); });
	}
}

function redrawAll() {
	for (const s of canvases) canvasRedraw(s);
}

function fillStyle(argb) {
	if (cur.fill !== argb) { cur.fill = argb; cur.ctx.fillStyle = css(argb); }
	return cur.ctx;
}

function strokeStyle(argb, width, cap) {
	const ctx = cur.ctx;
	if (cur.stroke !== argb) { cur.stroke = argb; ctx.strokeStyle = css(argb); }
	if (cur.lw !== width) { cur.lw = width; ctx.lineWidth = width; }
	ctx.lineCap = cap;
	ctx.beginPath();
	return ctx;
}

const POLYLINE_RUN = 32; // js_polyline's segments per stroke

const SYSTEM_FONT = 'system-ui, -apple-system, "Segoe UI", Roboto, sans-serif';

// ---- the semantics mirror (semantics_web.odin) ----

// The Auto_Kind values it shows.
const AUTO = {TEXT: 0, REGION: 1, CONTROL: 2};
const SEM = 21; // SEM_STRIDE
let semanticsOn = false; // nv.start's `semantics`

// A canvas's recorded items as invisible elements over it: text as a span in the drawn font at the
// drawn place, a Control as a button (named by its tooltip, else its text, else the text drawn
// inside it after it), a link area as an <a> around the text drawn inside it. What a later Barrier
// covers is left out. Elements are kept by what they say, so a redraw moves them and a focused
// one keeps the focus.
function semSync(id, p, n, tp) {
	const s = els[id].nvCanvas;
	if (!s) return;
	if (!s.sem) {
		s.sem = document.createElement("div");
		s.sem.className = "nv-sem";
		s.sem.addEventListener("click", (e) => semClick(s, e));
		s.c.setAttribute("aria-hidden", "true");
		s.wrap.append(s.sem);
		s.semEls = new Map();
	}
	const f = n > 0 ? mem.loadF64Array(p, n * SEM) : null;
	const str = (o, len) => (len > 0 ? S(tp + o, len) : "");
	const center = (q, r) => {
		const cx = q.x + q.w / 2, cy = q.y + q.h / 2;
		return cx >= r.x && cy >= r.y && cx < r.x + r.w && cy < r.y + r.h;
	};
	const items = [];
	for (let i = 0; i < n; i++) {
		const b = i * SEM, kind = f[b];
		// The box before the clip places it; a tap goes to the middle of what shows.
		const it = {kind, x: f[b + 1], y: f[b + 2], w: f[b + 3], h: f[b + 4], at: [f[b + 5], f[b + 6]]};
		if (kind === AUTO.TEXT) {
			it.say = str(f[b + 11], f[b + 12]);
			it.size = f[b + 15];
			it.weight = f[b + 16];
			it.italic = f[b + 17] !== 0;
			it.family = fontFamily(f[b + 18]);
			it.ls = f[b + 19];
		} else if (kind === AUTO.CONTROL) {
			it.say = str(f[b + 9], f[b + 10]) || str(f[b + 11], f[b + 12]);
			it.type = str(f[b + 7], f[b + 8]);
			it.value = f[b + 20]; // Auto_Value: 0 none, 1 off, 2 on
		} else {
			it.say = str(f[b + 13], f[b + 14]);
		}
		if (it.say || kind === AUTO.CONTROL) items.push(it);
	}
	const old = s.semEls, next = new Map(), seen = new Map(), kids = new Map([[s.sem, []]]);
	let link = null, ctl = null; // the areas text drawn inside goes into
	for (const it of items) {
		let key = `${it.kind}\u0000${it.say}`;
		const k = (seen.get(key) ?? 0) + 1;
		seen.set(key, k);
		key += `\u0000${k}`;
		let el = old.get(key);
		if (el) old.delete(key);
		else el = semCreate(it);
		next.set(key, el);
		it.el = el;
		if (ctl && !center(it, ctl)) ctl = null;
		if (link && !center(it, link)) link = null;
		let box = null;
		if (it.kind === AUTO.REGION) {
			link = it;
			ctl = null;
		} else if (it.kind === AUTO.CONTROL) {
			ctl = it; // after the link it is in, not inside: a button in a link is not valid HTML
		} else {
			box = ctl ?? link;
		}
		const parent = box ? box.el : s.sem;
		if (!kids.has(parent)) kids.set(parent, []);
		kids.get(parent).push(el);
		semUpdate(el, it, box ? box.x : 0, box ? box.y : 0);
	}
	for (const [parent, list] of kids) semOrder(parent, list); // the root first: a link is in place before its text moves in
	// A link, or a button that has no name of its own, with no text shown in it (a row under a
	// sticky header) says nothing: it is left out.
	for (const it of items) {
		if (!(it.kind === AUTO.REGION || (it.kind === AUTO.CONTROL && !it.say))) continue;
		const display = kids.has(it.el) ? "" : "none";
		if (it.el.style.display !== display) it.el.style.display = display;
	}
	for (const el of old.values()) el.remove();
	s.semEls = next;
}

function semCreate(it) {
	if (it.kind === AUTO.TEXT) {
		const el = document.createElement("span");
		el.textContent = it.say;
		return el;
	}
	if (it.kind === AUTO.CONTROL) {
		const el = document.createElement("button");
		el.type = "button";
		if (it.say) el.setAttribute("aria-label", it.say);
		const role = SEM_ROLES[it.type];
		if (role) el.setAttribute("role", role[0]);
		return el;
	}
	const el = document.createElement("a");
	el.href = it.say;
	return el;
}

// A Control's type: its role and the attribute its value sets. Other types with a value are toggle
// buttons (aria-pressed).
const SEM_ROLES = {Tab: ["tab", "aria-selected"], Switch: ["switch", "aria-checked"],
	Checkbox: ["checkbox", "aria-checked"], Radio: ["radio", "aria-checked"]};

// Puts parent's children in list's order, moving only what is out of place (a moved element loses
// the focus). Children not in the list stay after them until they go.
function semOrder(parent, list) {
	let at = parent.firstChild;
	for (const el of list) {
		if (el === at) at = at.nextSibling;
		else parent.insertBefore(el, at);
	}
}

// Only what changed is written; (ox, oy) is the parent box's corner. Elements move by transform,
// so a scrolling canvas's mirror needs no layout.
function semUpdate(el, it, ox, oy) {
	const st = el.style, x = it.x - ox, y = it.y - oy;
	if (el.nvX !== x || el.nvY !== y) {
		el.nvX = x;
		el.nvY = y;
		semTransform(el);
	}
	if (el.nvH !== it.h) {
		el.nvH = it.h;
		st.height = `${it.h}px`;
		if (it.kind === AUTO.TEXT) st.lineHeight = `${it.h}px`;
	}
	if (it.kind === AUTO.TEXT) {
		const font = `${it.italic ? "italic" : "normal"} ${it.weight} ${it.size}px ${it.family} ${it.ls}`;
		if (el.nvFont !== font) {
			el.nvFont = font;
			el.nvNat = 0;
			st.fontStyle = it.italic ? "italic" : "normal";
			st.fontWeight = String(it.weight);
			st.fontSize = `${it.size}px`;
			st.fontFamily = it.family;
			st.letterSpacing = it.ls ? `${it.ls}px` : "";
			semMeasureSoon(el);
		}
		if (el.nvW !== it.w) {
			el.nvW = it.w;
			if (el.nvNat > 0) semScale(el);
		}
	} else if (el.nvW !== it.w) {
		el.nvW = it.w;
		st.width = `${it.w}px`;
	}
	if (it.kind === AUTO.CONTROL && it.value) {
		const attr = SEM_ROLES[it.type]?.[1] ?? "aria-pressed", on = it.value === 2 ? "true" : "false";
		if (el.getAttribute(attr) !== on) el.setAttribute(attr, on);
	}
	el.nvAt = it.at;
}

// HTML text comes out a little wider or narrower than the canvas's, so a span is scaled to the
// drawn width. New ones are measured after the next paint, when the layout is clean, all at once.
const semPending = new Set();
let semMeasureQueued = false;
function semMeasureSoon(el) {
	semPending.add(el);
	if (semMeasureQueued) return;
	semMeasureQueued = true;
	requestAnimationFrame(() => setTimeout(() => {
		semMeasureQueued = false;
		const list = [...semPending].filter((e) => e.isConnected);
		semPending.clear();
		const widths = list.map((e) => e.getBoundingClientRect().width / (e.nvK || 1));
		list.forEach((e, i) => { e.nvNat = widths[i]; semScale(e); });
	}, 0));
}

// A face that loaded widens or narrows them too.
function semRefitAll() {
	for (const s of canvases) {
		if (s.semEls) for (const el of s.semEls.values()) if (el.tagName === "SPAN") semMeasureSoon(el);
	}
}

function semScale(el) {
	el.nvK = el.nvNat > 0 ? el.nvW / el.nvNat : 1;
	semTransform(el);
}

function semTransform(el) {
	const k = el.nvK ?? 1;
	el.style.transform = `translate(${el.nvX}px, ${el.nvY}px)${Math.abs(k - 1) > 0.002 ? ` scaleX(${k})` : ""}`;
}

// A click the browser opens a link for in a new tab or window, not the app's.
const linkModified = (e) => e.ctrlKey || e.metaKey || e.shiftKey;

// A screen reader's or the keyboard's activation is a tap at the element's centre on the canvas
// (the pointer never reaches the mirror). A link with a modifier opens as a link.
function semClick(s, e) {
	const el = e.target.closest("a, button");
	if (!el || !el.nvAt) return;
	if (el.tagName === "A" && linkModified(e)) return;
	e.preventDefault();
	const [x, y] = el.nvAt;
	ex.nv_web_pointer(s.h, 0, x, y, 0, 0);
	ex.nv_web_pointer(s.h, 2, x, y, 0, 0);
}

// ---- bitmaps and fonts ----

// A bitmap is decoded off the main thread (createImageBitmap) for the canvas and shown through a
// blob URL by <img>; Odin already knows its size from the header (imagesize.odin).
const bitmaps = [null];
const fonts = [null];
const IOS = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1);

function bitmapCreate(bytes) {
	const b = {blob: new Blob([bytes]), image: null, url: null, alive: true};
	createImageBitmap(b.blob).then((img) => {
		if (!b.alive) { img.close(); return; }
		b.image = img;
		redrawAll();
	}, () => {});
	bitmaps.push(b);
	return bitmaps.length - 1;
}

// A bitmap from RGBA pixels (straight alpha, as ImageData) is a <canvas> of its size: canvases
// draw it at once, and new pixels show on their next draw. <img> gets a PNG of the pixels of the
// version it was set to (toBlob, encoded off the main thread). 0 if the browser has no such canvas.
function bitmapRgba(w, h, p) {
	const image = document.createElement("canvas");
	image.width = w;
	image.height = h;
	const ctx = image.getContext("2d");
	if (!ctx) return 0;
	const b = {blob: null, image, ctx, url: null, alive: true, version: 0, urlVersion: -1, encoding: -1, waiting: new Set()};
	bitmapPut(b, p);
	bitmaps.push(b);
	return bitmaps.length - 1;
}

// putImageData copies: the view of wasm memory is dropped at once.
function bitmapPut(b, p) {
	const w = b.image.width, h = b.image.height;
	b.ctx.putImageData(new ImageData(new Uint8ClampedArray(mem.memory.buffer, p, w * h * 4), w, h), 0, 0);
	b.version++;
}

// Shows a pixel bitmap in an <img>: a URL per version, the older one revoked once a newer exists.
// One encode a version serves every <img> waiting for it (`b.waiting`); `img.nvBitmap` /
// `nvVersion` skip one that a later js_image_set overtook.
function imageRgba(img, b) {
	const v = b.version;
	img.nvVersion = v;
	if (b.urlVersion === v) { img.src = b.url; return; }
	b.waiting.add(img);
	if (b.encoding === v) return;
	b.encoding = v;
	b.image.toBlob((blob) => {
		if (!b.alive) return;
		if (!blob) { if (b.encoding === v) b.encoding = -1; return; } // the next js_image_set tries again
		if (b.urlVersion < v) {
			if (b.url) URL.revokeObjectURL(b.url);
			b.url = URL.createObjectURL(blob);
			b.urlVersion = v;
		}
		for (const w of b.waiting) {
			if (w.nvBitmap === b && w.nvVersion > v) continue; // a newer encode serves it
			b.waiting.delete(w);
			if (w.nvBitmap === b) w.src = b.url; // an older version's too: its encode may land later
		}
	});
}

// ---- assets and downloads ----

const assets = new Map(); // path under app/assets -> bytes, all loaded before the app starts

// nv.prefetch: GETs started with the page, before the wasm runs. js_fetch takes one, once, for a GET
// with the same URL and headers and no cookies; one that failed is sent again.
const prefetched = new Map(); // fetchKey -> Promise<Response>
const fetchKey = (url, headers) => [url, ...[...new Headers(headers)].map(([k, v]) => `${k}: ${v}`)].join("\n");
function prefetch(url, headers = {}) {
	const key = fetchKey(url, headers);
	if (prefetched.has(key)) return;
	const res = fetch(url, {headers});
	res.catch(() => {}); // not unhandled while it waits
	prefetched.set(key, res);
}

// `status` 0 without a response.
function deliver(f, status, bytes) {
	if (!ex) return;
	if (!bytes) { ex.nv_web_fetched(f, status, 0, -1); return; }
	const p = ex.nv_web_alloc(bytes.length);
	mem.loadBytes(p, bytes.length).set(bytes);
	ex.nv_web_fetched(f, status, p, bytes.length);
}

// ---- theme ----

const darkQuery = window.matchMedia("(prefers-color-scheme: dark)");

function systemAccent() {
	if (!CSS.supports("color", "AccentColor")) return 0;
	const probe = document.createElement("div");
	probe.style.color = "AccentColor";
	document.body.append(probe);
	const m = getComputedStyle(probe).color.match(/[\d.]+/g);
	probe.remove();
	if (!m || m.length < 3) return 0;
	const a = m.length > 3 ? Math.round(Number(m[3]) * 255) : 255;
	return ((a << 24) | (Number(m[0]) << 16) | (Number(m[1]) << 8) | Number(m[2])) >>> 0;
}

// ---- the popup menu ----

const ICON_CHECK = 8; // nv.Icon.Done

// A card of item buttons on a transparent barrier over #nv-app: a click on the barrier or Escape
// dismisses (-1), an item answers its index. Answers go out from a later task, after the element is
// released; menuEnd (js_menu_close, or the answer) makes sure there is at most one.
function menuCreate(h) {
	const barrier = document.createElement("div");
	barrier.className = "nv-menu-barrier";
	const card = document.createElement("div");
	card.className = "nv-menu";
	card.setAttribute("role", "menu");
	barrier.append(card);
	const m = {h, barrier, card, id: 0, ended: false, timer: 0};
	barrier.nvMenu = m;
	barrier.addEventListener("click", (e) => { if (e.target === barrier) menuAnswer(m, -1); });
	barrier.addEventListener("contextmenu", (e) => { e.preventDefault(); menuAnswer(m, -1); });
	card.addEventListener("click", (e) => {
		const b = e.target.closest(".nv-menu-item");
		if (b && !b.disabled) menuAnswer(m, [...card.children].indexOf(b));
	});
	m.onKey = (e) => {
		if (e.key !== "Escape" && e.key !== "ArrowDown" && e.key !== "ArrowUp") return;
		e.preventDefault();
		e.stopPropagation();
		if (e.key === "Escape") { menuAnswer(m, -1); return; }
		const items = [...card.querySelectorAll(".nv-menu-item:not(:disabled)")];
		if (!items.length) return;
		const i = items.indexOf(document.activeElement), d = e.key === "ArrowDown" ? 1 : -1;
		items[i < 0 ? (d > 0 ? 0 : items.length - 1) : (i + d + items.length) % items.length].focus();
	};
	m.id = put(barrier);
	return m.id;
}

function menuItem(id, p, n, icon, destructive, disabled, checked) {
	const m = els[id].nvMenu;
	const b = document.createElement("button");
	b.type = "button";
	b.className = destructive ? "nv-menu-item nv-danger" : "nv-menu-item";
	b.setAttribute("role", checked ? "menuitemcheckbox" : "menuitem");
	if (checked) b.setAttribute("aria-checked", "true");
	b.disabled = !!disabled;
	if (icon > 0) b.append(iconSvg(icon));
	const t = document.createElement("span");
	t.textContent = S(p, n);
	b.append(t);
	if (checked) {
		const c = document.createElement("span");
		c.className = "nv-menu-check";
		c.textContent = "✓";
		b.append(c);
	}
	m.card.append(b);
}

// Below (x, y, w, h) in the anchor, its left edge on the area's; above it when there is no room
// below, and inside the app either way.
function menuOpen(id, anchor, x, y, w, h) {
	const m = els[id].nvMenu;
	const app = document.getElementById("nv-app");
	if (m.card.querySelector("svg")) m.card.classList.add("nv-menu-icons");
	app.append(m.barrier);
	const a = app.getBoundingClientRect(), r = els[anchor] ? els[anchor].getBoundingClientRect() : a;
	const cw = m.card.offsetWidth, ch = m.card.offsetHeight, margin = 8;
	const ax = r.left - a.left + x, ay = r.top - a.top + y;
	let top = ay + h;
	if (top + ch > a.height - margin && ay - ch >= margin) top = ay - ch;
	m.card.style.left = `${Math.max(margin, Math.min(ax, a.width - cw - margin))}px`;
	m.card.style.top = `${Math.max(margin, Math.min(top, a.height - ch - margin))}px`;
	document.addEventListener("keydown", m.onKey, true);
	m.focus = document.activeElement;
	const first = m.card.querySelector(".nv-menu-item:not(:disabled)");
	if (first) first.focus({preventScroll: true});
}

// Takes it off the screen and gives the focus back.
function menuHide(m) {
	if (m.hidden) return;
	m.hidden = true;
	document.removeEventListener("keydown", m.onKey, true);
	const had = m.barrier.contains(document.activeElement);
	m.barrier.remove();
	if (had && m.focus && m.focus.isConnected) m.focus.focus({preventScroll: true});
}

function menuEnd(m) {
	if (m.ended) return;
	m.ended = true;
	clearTimeout(m.timer);
	menuHide(m);
	release(m.id);
}

function menuAnswer(m, i) {
	if (m.ended || m.timer) return;
	menuHide(m);
	m.timer = setTimeout(() => {
		if (m.ended) return;
		menuEnd(m);
		event(EV.MENU_PICK, m.h, i);
	});
}

// ---- the import module ----

// lock_acquire's locks this page holds: name -> the release of navigator.locks' request.
const heldLocks = new Map();

const imports = {
	js_app: () => put(document.getElementById("nv-app")),
	js_create: (tp, tn, cp, cn) => {
		const el = document.createElement(S(tp, tn));
		const c = S(cp, cn);
		if (c) el.className = c;
		return put(el);
	},
	js_release: release,
	js_append: (p, c) => els[p].append(els[c]),
	js_place: (id, x, y, w, h) => {
		const s = els[id].style;
		s.left = `${x}px`;
		s.top = `${y}px`;
		s.width = `${w}px`;
		s.height = `${h}px`;
	},
	js_measure: (id, p) => {
		const r = measure(els[id]), out = new Float64Array(mem.memory.buffer, p, 2);
		out[0] = r.width;
		out[1] = r.height;
	},
	js_measure_wrapped: (id, width) => measure(els[id], width).height,
	js_observe_size: (id) => {
		new ResizeObserver((entries) => {
			for (const e of entries) ex.nv_web_resize(e.contentRect.width, e.contentRect.height);
		}).observe(els[id]);
	},
	js_clear: (id) => els[id].replaceChildren(),
	// A label is a box centering its text, cut with an ellipsis unless it wraps (nv.css).
	// Its text in a span, or with a link an <a> (a new tab; a tap row's own on a plain click).
	js_label: (cp, cn, up, un) => {
		const el = document.createElement("div");
		el.className = S(cp, cn);
		const url = S(up, un);
		el.nvText = document.createElement(url ? "a" : "span");
		if (url) {
			el.nvText.href = url;
			el.nvText.target = "_blank";
			el.nvText.rel = "noopener";
			el.nvText.draggable = false; // a mouse drag stays a Scroll's hdrag (as an Image's <img>)
		}
		el.append(el.nvText);
		return put(el);
	},
	js_text: (id, p, n) => {
		const el = els[id];
		if (el.nvRun) el.nvRun.data = S(p, n); // after the label's runs
		else (el.nvText || el).textContent = S(p, n);
	},
	js_label_run: (id, run) => {
		const el = els[id];
		if (!el.nvRun) {
			el.nvRun = document.createTextNode(el.nvText.textContent);
			el.nvText.replaceChildren(el.nvRun);
		}
		el.nvText.insertBefore(els[run], el.nvRun);
	},
	js_remove: (id) => els[id].remove(),
	js_style: (id, kp, kn, vp, vn) => els[id].style.setProperty(S(kp, kn), S(vp, vn)),
	js_attr: (id, kp, kn, vp, vn) => els[id].setAttribute(S(kp, kn), S(vp, vn)),
	js_class: (id, cp, cn, on) => {
		const name = S(cp, cn);
		els[id].classList.toggle(name, !!on);
		if (on && name === "nv-below") releaseHidden(); // a pushed page covers this one
	},
	js_hidden: (id, on) => {
		const el = els[id];
		// display: none drops a scroller's offset: a Scroll inside keeps it (once it renders again).
		const scrolls = [el, ...el.querySelectorAll(".nv-scroll")].filter((s) => s.classList.contains("nv-scroll"));
		if (on) for (const s of scrolls) if (s.scrollTop > 0) keptScroll.set(s, s.scrollTop);
		el.classList.toggle("nv-hidden", !!on);
		if (!on) for (const s of scrolls) {
			if (!keptScroll.has(s) || s.getClientRects().length === 0) continue; // still under a hidden one
			s.scrollTop = keptScroll.get(s);
			keptScroll.delete(s);
		}
		if (on) releaseHidden();
		else redrawStale();
	},
	js_inert: (id, on) => { els[id].inert = !!on; },
	// A group without `disabled` of its own (a segmented control) disables its buttons.
	js_disabled: (id, on) => {
		const el = els[id];
		if ("disabled" in el) el.disabled = !!on;
		else for (const b of el.querySelectorAll("button")) b.disabled = !!on;
	},
	js_focus: (id) => els[id].focus(),
	js_blur: (id) => els[id].blur(),
	js_focused: (id) => document.activeElement === els[id],
	js_input_focus: (id, all) => {
		const el = els[id];
		el.focus();
		if (all) el.select();
		else el.setSelectionRange(el.value.length, el.value.length);
	},
	// nv.Keyboard: Text, Sentences, Number, Signed_Number, Decimal. A signed number gets the numeric
	// pad (Android's has a minus) except on iOS, whose pads have none: the text keyboard there.
	js_input_kind: (id, kind, secure) => {
		const el = els[id];
		if (secure) {
			el.type = "password";
			el.setAttribute("autocapitalize", "off");
			el.spellcheck = false;
		}
		const mode = [null, null, "numeric", IOS ? null : "numeric", "decimal"][kind];
		if (mode) el.setAttribute("inputmode", mode);
		if (kind === 1) el.setAttribute("autocapitalize", "sentences");
		if (kind >= 2) { el.setAttribute("autocapitalize", "off"); el.setAttribute("autocorrect", "off"); }
	},
	js_icon: (id, icon) => els[id].append(iconSvg(icon)),
	js_listen: (id, kind, h, arg) => {
		const el = els[id];
		if (kind === EV.INPUT_CHANGE) {
			el.addEventListener("input", () => event(kind, h, arg));
		} else if (kind === EV.INPUT_SUBMIT) {
			el.addEventListener("keydown", (e) => {
				if (e.key === "Enter" && !e.isComposing) { e.preventDefault(); event(kind, h, arg); }
			});
		} else if (kind === EV.TOGGLE) {
			el.addEventListener("change", () => event(kind, h, el.checked ? 1 : 0));
		} else if (kind === EV.SELECT) {
			el.addEventListener("change", () => event(kind, h, el.selectedIndex));
		} else if (kind === EV.SLIDER) { // arg: the end of a drag (or a key)
			el.addEventListener("input", () => event(kind, h, 0));
			el.addEventListener("change", () => event(kind, h, 1));
		} else if (kind === EV.TAP) { // a tap row: not what a control or a tap row inside takes
			// A link inside (Label.link) is the row's on a plain click, not followed; the browser's alone
			// with a modifier (linkModified).
			const link = (e) => e.target.closest("a[href]");
			const own = (e) => e.target.closest(".nv-tap, button, input, select, textarea, canvas") === el && !(link(e) && linkModified(e));
			const up = () => el.classList.remove("nv-pressed");
			el.addEventListener("pointerdown", (e) => { if (e.button === 0 && own(e)) el.classList.add("nv-pressed"); });
			for (const t of ["pointerup", "pointerleave", "pointercancel"]) el.addEventListener(t, up);
			el.addEventListener("click", (e) => {
				if (!own(e)) return;
				if (link(e)) e.preventDefault();
				event(kind, h, 0);
			});
		} else if (kind === EV.SEGMENT) {
			el.addEventListener("click", (e) => {
				const b = e.target.closest(".nv-segment");
				if (b && b.parentElement === el) event(kind, h, [...el.children].indexOf(b));
			});
		} else {
			el.addEventListener("click", () => event(kind, h, arg));
		}
	},
	// A Scroll with on_refresh: a drag that starts going down with the content at its top is the
	// pull's (past PULL_SLOP), and the browser neither scrolls nor overscrolls for it. As Android's
	// SwipeRefreshLayout it follows the newest finger, and one left when that lifts, without a jump.
	js_scroll_pull: (id, h) => {
		const el = els[id];
		let start = null, startX = 0, pulling = false, active = -1;
		const touch = (list) => [...list].find((t) => t.identifier === active);
		const switchTo = (t, from) => { start += t.clientY - from.clientY; active = t.identifier; };
		el.addEventListener("touchstart", (e) => {
			const t = e.changedTouches[0], cur = touch(e.touches);
			if (start !== null && cur && t !== cur) { switchTo(t, cur); return; } // another finger
			if (e.touches.length !== 1) return;
			start = el.scrollTop <= 0 ? t.clientY : null;
			startX = t.clientX;
			active = t.identifier;
			pulling = false;
		}, {passive: true});
		el.addEventListener("touchmove", (e) => {
			const t = start === null ? null : touch(e.touches);
			if (!t) return;
			const dy = t.clientY - start, dx = Math.abs(t.clientX - startX);
			if (!pulling && (dy < 0 || (dx > PULL_SLOP && dx > dy))) { start = null; return; } // up or sideways: the browser's
			if (e.cancelable) e.preventDefault();
			if (!pulling && dy > PULL_SLOP) pulling = true;
			if (pulling) ex.nv_web_scroll_pull(h, 1, dy);
		}, {passive: false});
		const end = (kind) => (e) => {
			const lifted = touch(e.changedTouches);
			if (start === null || !lifted) return;
			if (kind === 2 && e.touches.length > 0) { switchTo(e.touches[0], lifted); return; } // the one left goes on
			if (pulling) ex.nv_web_scroll_pull(h, kind, lifted.clientY - start);
			start = null;
			pulling = false;
		};
		el.addEventListener("touchend", end(2));
		el.addEventListener("touchcancel", end(3));
	},
	// A Scroll's offset (nv_web_scrolled) and, as its Scroll asks (flags 1 hdrag, 2 hwheel, 4 barrier):
	// the primary press for nv_web_scroll_press (scroll_press), which the barrier may swallow before
	// anything under it is pressed, and hdrag may take once it goes sideways first: the Scroll then
	// doesn't scroll for it (touch-action: pan-y) and its click goes nowhere; a sideways wheel.
	js_scroll_watch: (id, h, flags) => {
		const el = els[id];
		// A scroll event comes a frame late: not once the element (and h) is released.
		el.addEventListener("scroll", () => { if (els[id] === el) ex.nv_web_scrolled(h); }, {passive: true});
		const at = (e) => elPoint(el, e);
		let swallow = false, down = null; // down: the pointer scroll_press follows
		if (flags & 5) {
			el.addEventListener("pointerdown", (e) => {
				if (!e.isPrimary || e.button !== 0) return;
				const v = ex.nv_web_scroll_press(h, 0, ...at(e));
				swallow = v === V_SWALLOW;
				down = v === V_WATCH ? e.pointerId : null;
				if (swallow) e.stopPropagation();
			}, true);
			// A swallowed press's mousedown (a tap's too) neither focuses an input nor opens a select.
			el.addEventListener("mousedown", (e) => {
				if (!swallow) return;
				e.stopPropagation();
				e.preventDefault();
			}, true);
			el.addEventListener("click", (e) => {
				if (!swallow || e.detail === 0) return; // a key's or a screen reader's click is no press
				swallow = false;
				e.stopPropagation();
				e.preventDefault();
			}, true);
		}
		if (flags & 1) {
			el.style.touchAction = "pan-y";
			el.addEventListener("pointermove", (e) => {
				if (down !== e.pointerId) return;
				const v = ex.nv_web_scroll_press(h, 1, ...at(e));
				if (v === V_PASS) down = null;
				if (v === V_TAKE) {
					swallow = true;
					try { el.setPointerCapture(e.pointerId); } catch (err) {}
					for (const p of el.querySelectorAll(".nv-pressed")) p.classList.remove("nv-pressed");
				}
				if (v === V_TAKE || v === V_HELD) e.preventDefault();
			}, true);
			const end = (kind) => (e) => {
				if (down !== e.pointerId) return;
				ex.nv_web_scroll_press(h, kind, ...at(e));
				down = null;
			};
			el.addEventListener("pointerup", end(2), true);
			el.addEventListener("pointercancel", end(3), true);
		}
		if (flags & 2) {
			el.addEventListener("wheel", (e) => {
				if (Math.abs(e.deltaX) <= Math.abs(e.deltaY)) return;
				const [x, y] = at(e);
				const k = e.deltaMode === 1 ? SCROLL_LINE : e.deltaMode === 2 ? el.clientWidth : 1;
				if (ex.nv_web_scroll_hwheel(h, x, y, e.deltaX * k)) e.preventDefault();
			}, {passive: false});
		}
	},
	js_value: (id, bp, bn) => putS(els[id].value, bp, bn),
	js_set_value: (id, p, n) => { els[id].value = S(p, n); },
	js_prop_set: (id, p, n, v) => {
		const el = els[id], k = S(p, n);
		el[k] = typeof el[k] === "boolean" ? v !== 0 : v;
	},
	js_prop_get: (id, p, n) => Number(els[id][S(p, n)]),
	// A <select>'s option, else a segment: a button with the check Material shows on the selected one.
	js_option_add: (id, p, n) => {
		const el = els[id];
		if (el.tagName === "SELECT") { el.append(new Option(S(p, n))); return; }
		const b = document.createElement("button");
		b.type = "button";
		b.className = "nv-segment";
		b.setAttribute("role", "radio");
		b.setAttribute("aria-checked", "false");
		const t = document.createElement("span");
		t.textContent = S(p, n);
		b.append(iconSvg(ICON_CHECK), t);
		el.append(b);
	},
	js_segment_select: (id, i) => {
		[...els[id].children].forEach((b, j) => {
			b.classList.toggle("nv-selected", j === i);
			b.setAttribute("aria-checked", j === i ? "true" : "false");
		});
	},
	js_menu_create: menuCreate,
	js_menu_item: menuItem,
	js_menu_open: menuOpen,
	js_menu_close: (id) => menuEnd(els[id].nvMenu),
	js_title: (p, n) => { document.title = S(p, n); },
	js_root_style: (kp, kn, vp, vn) => document.documentElement.style.setProperty(S(kp, kn), S(vp, vn)),
	js_history: historySync,
	js_show_page: () => redrawStale(),

	js_list_create: listCreate,
	js_list_count: (id, n) => listCount(els[id].nvList, n),

	js_canvas_create: canvasCreate,
	js_canvas_redraw: (id) => canvasRedraw(els[id].nvCanvas),
	js_canvas_focus: (id) => canvasFocus(els[id].nvCanvas),
	js_semantics: () => semanticsOn,
	js_sem_sync: semSync,
	js_tip_bubble_show: tipBubbleShow,
	js_tip_bubble_hide: tipBubbleHide,
	js_fill_rect: (x, y, w, h, c) => fillStyle(c).fillRect(x, y, w, h),
	js_stroke_rect: (x, y, w, h, c, lw) => {
		const ctx = strokeStyle(c, lw, "butt");
		ctx.lineJoin = "miter";
		ctx.strokeRect(x, y, w, h);
	},
	js_line: (x0, y0, x1, y1, c, lw) => {
		const ctx = strokeStyle(c, lw, "round");
		ctx.moveTo(x0, y0);
		ctx.lineTo(x1, y1);
		ctx.stroke();
	},
	js_fill_ellipse: (x, y, w, h, c) => {
		const ctx = fillStyle(c);
		ctx.beginPath();
		ctx.ellipse(x + w / 2, y + h / 2, Math.abs(w / 2), Math.abs(h / 2), 0, 0, 2 * Math.PI);
		ctx.fill();
	},
	js_stroke_ellipse: (x, y, w, h, c, lw) => {
		const ctx = strokeStyle(c, lw, "butt");
		ctx.ellipse(x + w / 2, y + h / 2, Math.abs(w / 2), Math.abs(h / 2), 0, 0, 2 * Math.PI);
		ctx.stroke();
	},
	js_arc: (cx, cy, r, start, sweep, c, lw) => {
		const ctx = strokeStyle(c, lw, "butt");
		const a0 = start * Math.PI / 180;
		ctx.arc(cx, cy, r, a0, a0 + sweep * Math.PI / 180, sweep < 0);
		ctx.stroke();
	},
	// A fresh view per call: wasm memory growth detaches the old ones. Only this sets a round join
	// (strokeRect sets its miter; the others have no corners).
	// A long path is stroked in runs of POLYLINE_RUN segments, each from the last one's end: Chrome's
	// GL raster (Linux) takes ~10x as long over one long self-overlapping stroke (a recorder's dense
	// trace: 150 ms for 2400 points, 14 ms in runs). A joint between runs has two butt ends instead
	// of a round join, unseen at a trace's width (a wide stroke turning sharply shows a notch there).
	// Within a run a self-crossing is drawn once; where two runs cross, or on the inner side of a
	// turn between runs, a translucent colour is drawn twice.
	js_polyline: (p, n, c, lw) => {
		const pts = mem.loadF64Array(p, n * 2);
		const ctx = strokeStyle(c, lw, "butt");
		ctx.lineJoin = "round";
		for (let s = 0; s + 1 < n; s += POLYLINE_RUN) {
			if (s > 0) ctx.beginPath();
			ctx.moveTo(pts[2 * s], pts[2 * s + 1]);
			const e = Math.min(n - 1, s + POLYLINE_RUN);
			for (let i = s + 1; i <= e; i++) ctx.lineTo(pts[2 * i], pts[2 * i + 1]);
			ctx.stroke();
		}
	},
	// draw_lines: every segment in one path, one stroke (a stroke per segment costs ~5x on Chrome's GPU canvas).
	js_lines: (p, n, c, lw) => {
		const seg = mem.loadF64Array(p, n * 4);
		const ctx = strokeStyle(c, lw, "round");
		for (let i = 0; i < seg.length; i += 4) {
			ctx.moveTo(seg[i], seg[i + 1]);
			ctx.lineTo(seg[i + 2], seg[i + 3]);
		}
		ctx.stroke();
	},
	js_fill_polygon: (p, n, c) => {
		const pts = mem.loadF64Array(p, n * 2);
		const ctx = fillStyle(c);
		ctx.beginPath();
		ctx.moveTo(pts[0], pts[1]);
		for (let i = 2; i < pts.length; i += 2) ctx.lineTo(pts[i], pts[i + 1]);
		ctx.closePath();
		ctx.fill(); // non-zero
	},
	js_clip_push: (x, y, w, h) => {
		const ctx = cur.ctx;
		ctx.save(); // the state cache stays right: nothing changes yet
		ctx.beginPath();
		ctx.rect(x, y, w, h);
		ctx.clip();
	},
	js_clip_pop: () => {
		cur.ctx.restore(); // colours, width and font go back to what clip_push saw
		cur.fill = cur.stroke = cur.font = cur.lw = cur.spacing = undefined;
	},
	js_transform_push: (cx, cy, angle, sx, sy) => {
		const ctx = cur.ctx;
		ctx.save(); // popped like a clip
		ctx.translate(cx, cy);
		if (sx !== 1 || sy !== 1) ctx.scale(sx, sy);
		ctx.rotate(angle);
		ctx.translate(-cx, -cy);
	},
	// (x, y) is the top-left of the line box (`line` high, 0 for the font's): the baseline is the
	// font's ascent below it, scaled with the box.
	js_draw_text: (p, n, x, y, size, weight, italic, font, c, ls, line) => {
		const ctx = fillStyle(c);
		const baseline = textBaseline(textFont(cur, size, weight, italic, font), line);
		ctx.textBaseline = "alphabetic";
		spacedText(cur, S(p, n), x, y + baseline, ls);
	},
	js_draw_text_rotated: (p, n, x, y, angle, size, weight, italic, font, c, ls, line) => {
		const ctx = fillStyle(c);
		const baseline = textBaseline(textFont(cur, size, weight, italic, font), line);
		textSpacing(cur, ls); // before the save: the restore keeps it, as the cache says
		ctx.save(); // the transform only; fill and font stay what the cache says
		ctx.translate(x, y);
		ctx.rotate(angle);
		ctx.textBaseline = "alphabetic";
		spacedText(cur, S(p, n), 0, baseline, ls);
		ctx.restore();
	},
	js_measure_text: (p, n, size, weight, italic, font, ls) => {
		const s = measurer();
		textFont(s, size, weight, italic, font);
		const t = S(p, n);
		if (textSpacing(s, ls)) return s.ctx.measureText(t).width;
		return s.ctx.measureText(t).width + ls * [...t].length;
	},
	js_text_height: (size, weight, italic, font) => textFont(measurer(), size, weight, italic, font).height,
	js_offscreen_begin: (w, h) => {
		const c = document.createElement("canvas");
		c.width = w;
		c.height = h;
		const ctx = c.getContext("2d", {willReadFrequently: true});
		if (!ctx) return false;
		cur = {ctx, w, ht: h, ascent: new Map(), prev: cur};
		return true;
	},
	// False when a cross-origin picture (js_fetch_image) tainted it: getImageData throws.
	js_offscreen_end: (p) => {
		const {ctx, w, ht, prev} = cur;
		cur = prev;
		try {
			mem.loadBytes(p, w * ht * 4).set(ctx.getImageData(0, 0, w, ht).data);
			return true;
		} catch (e) {
			return false;
		}
	},
	js_alpha_push: (a) => {
		cur.ctx.save(); // popped like a clip
		cur.ctx.globalAlpha *= a;
	},
	js_draw_image: (id, x, y, w, h, smooth, alpha) => {
		const b = bitmaps[id];
		if (!b || !b.image) return; // still decoding: every canvas redraws once it is done
		const ctx = cur.ctx;
		const was = ctx.globalAlpha;
		ctx.globalAlpha = was * alpha;
		ctx.imageSmoothingEnabled = !!smooth;
		ctx.imageSmoothingQuality = "high";
		ctx.drawImage(b.image, x, y, w, h);
		ctx.imageSmoothingEnabled = true;
		ctx.globalAlpha = was;
	},

	js_bitmap: (p, n) => bitmapCreate(mem.loadBytes(p, n).slice()),
	// bitmap_fetch: an <img> loads it, so a server without CORS headers still shows (a canvas that
	// draws it is tainted: only render_offscreen reads one back, and fails). Its id (0 failed) and
	// size to Odin.
	js_fetch_image: (p, n, f) => {
		const src = S(p, n);
		const img = new Image();
		img.decoding = "async";
		img.onload = () => {
			bitmaps.push({blob: null, image: img, url: null, src, alive: true});
			if (ex) ex.nv_web_image(f, bitmaps.length - 1, img.naturalWidth, img.naturalHeight);
		};
		img.onerror = () => { if (ex) ex.nv_web_image(f, 0, 0, 0); };
		img.src = src;
	},
	js_bitmap_rgba: bitmapRgba,
	js_bitmap_set_rgba: (id, p) => { if (bitmaps[id]) bitmapPut(bitmaps[id], p); },
	js_bitmap_release: (id) => {
		const b = bitmaps[id];
		if (!b) return;
		b.alive = false;
		if (b.ctx) { b.image.width = b.image.height = 0; } // a pixel bitmap's canvas: its memory goes now
		else if (b.image && b.image.close) b.image.close(); // an <img> (js_fetch_image) has none
		if (b.url) URL.revokeObjectURL(b.url);
		bitmaps[id] = null;
	},
	js_image_set: (id, bmp, fit) => {
		const img = els[id];
		const b = bitmaps[bmp];
		img.nvBitmap = b;
		img.style.objectFit = ["contain", "cover", "fill"][fit] || "contain";
		if (!b) { img.removeAttribute("src"); img.classList.add("nv-hidden"); return; }
		if (b.ctx) {
			imageRgba(img, b);
		} else if (b.src) {
			img.src = b.src; // a fetched image's own URL
		} else {
			if (!b.url) b.url = URL.createObjectURL(b.blob);
			img.src = b.url;
		}
		img.classList.remove("nv-hidden");
	},

	js_font: (p, n, weight, italic) => {
		const id = fonts.length;
		let face;
		try {
			face = new FontFace(`nv-font-${id}`, mem.loadBytes(p, n).slice(), {weight: String(weight), style: italic ? "italic" : "normal"});
		} catch (e) {
			return 0;
		}
		fonts.push(face);
		document.fonts.add(face);
		face.load().then(() => { for (const s of canvases) s.ascent.clear(); sizer?.ascent.clear(); semRefitAll(); redrawAll(); ex.nv_web_fonts(); }, () => {});
		return id;
	},
	js_font_release: (id) => {
		if (fonts[id]) document.fonts.delete(fonts[id]);
		fonts[id] = null;
	},

	js_asset_size: (p, n) => {
		const a = assets.get(S(p, n));
		return a ? a.length : -1;
	},
	js_asset_copy: (p, n, bp, bn) => {
		const a = assets.get(S(p, n));
		if (a && a.length <= bn) mem.loadBytes(bp, a.length).set(a);
	},
	// No User-Agent: browsers send their own. A timeout aborts the request.
	js_fetch: (p, n, f, timeoutMs, mp, mn, hp, hn, bp, bn, cookies) => {
		const ctl = timeoutMs > 0 ? new AbortController() : null;
		let sent = false;
		const done = (status, b) => {
			if (sent) return;
			sent = true;
			clearTimeout(timer);
			deliver(f, status, b);
		};
		// A prefetched response ignores the abort: the timer answers for it.
		const timer = ctl ? setTimeout(() => { ctl.abort(); done(0, null); }, timeoutMs) : 0;
		const url = S(p, n);
		const init = {method: S(mp, mn) || "GET", headers: {}};
		for (const line of S(hp, hn).split("\n")) {
			const colon = line.indexOf(": ");
			if (colon > 0) init.headers[line.slice(0, colon)] = line.slice(colon + 2);
		}
		if (bn > 0) init.body = mem.loadBytes(bp, bn).slice();
		if (cookies) init.credentials = "include";
		if (ctl) init.signal = ctl.signal;
		const send = () => fetch(url, init);
		let res = null;
		if (prefetched.size && init.method === "GET" && !cookies) {
			try { // Headers throws on a value fetch rejects (status 0 below), not into the wasm
				const key = fetchKey(url, init.headers);
				res = prefetched.get(key)?.catch(send);
				prefetched.delete(key);
			} catch (e) {}
		}
		(res || send())
			.then((r) => r.arrayBuffer().then((b) => done(r.status, new Uint8Array(b))))
			.catch(() => done(0, null));
	},
	js_url_path: (bp, bn) => putS(location.pathname, bp, bn),
	js_url_set: (pp, pn, push) => {
		const p = S(pp, pn);
		if (push) historyPush(hdepth[hi], p);
		else history.replaceState({nv: hi}, "", p);
	},
	js_url_back: () => { if (hi > 0 && hdepth[hi - 1] === hdepth[hi]) historyGo(hi - 1); },
	// window.open answers null with noopener, opened or blocked alike.
	js_open_url: (p, n) => { window.open(S(p, n), "_blank", "noopener"); return true; },
	js_clipboard_set: (p, n) => {
		if (!navigator.clipboard) return false;
		navigator.clipboard.writeText(S(p, n)).catch(() => {});
		return true;
	},
	js_timeout: (ms, t) => { setTimeout(() => ex.nv_web_timer(t), ms); },
	js_lock: (p, n, t) => {
		const name = S(p, n);
		if (!navigator.locks) return imports.js_timeout(0, t);
		navigator.locks.request(name, () => new Promise((release) => { heldLocks.set(name, release); ex.nv_web_timer(t); }));
	},
	js_unlock: (p, n) => {
		const name = S(p, n);
		heldLocks.get(name)?.();
		heldLocks.delete(name);
	},
	js_file_open: (r, p, n) => fileOpen(r, S(p, n)),
	js_file_save: (r, p, n, dp, dn) => fileSave(r, S(p, n), mem.loadBytes(dp, dn).slice()),

	js_system_dark: () => darkQuery.matches,
	js_system_accent: systemAccent,
	js_color_scheme: (dark) => { document.documentElement.style.colorScheme = dark ? "dark" : "light"; },
	js_redraw_all: redrawAll,
};

// ---- files ----

// File_Status in nv.odin.
const FILE = {OK: 0, CANCELLED: 1, FAILED: 2};
let filePending = 0; // the open dialog's request, 0 for none
let fileInput = null;

// Copies the name and the bytes into wasm memory (nv_web_alloc), which nv_web_file takes over.
function fileDeliver(r, status, name, bytes) {
	const nb = enc.encode(name || "");
	const np = nb.length ? ex.nv_web_alloc(nb.length) : 0;
	if (nb.length) mem.loadBytes(np, nb.length).set(nb);
	const dp = bytes && bytes.length ? ex.nv_web_alloc(bytes.length) : 0;
	if (dp) mem.loadBytes(dp, bytes.length).set(bytes);
	ex.nv_web_file(r, status, np, nb.length, dp, bytes ? bytes.length : 0);
}

// A hidden <input type=file> in #nv-app (Safari wants it in the document). Browsers that never fire
// `cancel` leave the request pending until the next dialog, which reports it cancelled first.
function fileOpen(r, accept) {
	if (filePending) { const old = filePending; filePending = 0; fileDeliver(old, FILE.CANCELLED); }
	if (!fileInput) {
		fileInput = document.createElement("input");
		fileInput.type = "file";
		fileInput.style.display = "none";
		document.getElementById("nv-app").append(fileInput);
		fileInput.addEventListener("change", () => {
			const req = filePending, file = fileInput.files[0];
			filePending = 0;
			fileInput.value = "";
			if (!req) return;
			if (!file) { fileDeliver(req, FILE.CANCELLED); return; }
			file.arrayBuffer().then((b) => fileDeliver(req, FILE.OK, file.name, new Uint8Array(b)), () => fileDeliver(req, FILE.FAILED));
		});
		fileInput.addEventListener("cancel", () => {
			const req = filePending;
			filePending = 0;
			if (req) fileDeliver(req, FILE.CANCELLED);
		});
	}
	fileInput.accept = accept;
	filePending = r;
	fileInput.click();
}

// A download: the browser shows no save dialog, so it is done once it started.
function fileSave(r, name, bytes) {
	const url = URL.createObjectURL(new Blob([bytes]));
	const a = document.createElement("a");
	a.href = url;
	a.download = name;
	a.click();
	setTimeout(() => { URL.revokeObjectURL(url); fileDeliver(r, FILE.OK, name); }, 0);
}

// ---- the loader ----

// Debug builds send the app's stdout and uncaught errors to nvbuild's dev server too
// (POST /__nv/log), so they show in the terminal that ran the build, in order.
let logChain = Promise.resolve();
let logLine = "";

function devLog(text) {
	logLine += text;
	const nl = logLine.lastIndexOf("\n");
	if (nl < 0) return;
	const body = logLine.slice(0, nl + 1);
	logLine = logLine.slice(nl + 1);
	logChain = logChain.then(() => fetch("/__nv/log", {method: "POST", body}).catch(() => {}));
}

// Compiles as it downloads when the server sends application/wasm (instantiateStreaming refuses any
// other type, and a consumed body can't be retried), else from the whole bytes.
async function instantiate(response, imports) {
	const r = await response;
	if (WebAssembly.instantiateStreaming && (r.headers.get("Content-Type") || "").startsWith("application/wasm")) {
		return WebAssembly.instantiateStreaming(r, imports);
	}
	return WebAssembly.instantiate(await r.arrayBuffer(), imports);
}

async function loadAssets() {
	const list = await fetch("assets.json").then((r) => (r.ok ? r.json() : []), () => []);
	await Promise.all(list.map(async (p) => {
		const r = await fetch(`assets/${p}`);
		if (r.ok) assets.set(p, new Uint8Array(await r.arrayBuffer()));
	}));
}

// opts: {wasm, devLog, imports, semantics}. `imports(env)`, optional, returns the app's own import modules
// ({"app": {js_x: (...) => ...}}) for its `foreign import x "app"` blocks; `env` gives them the
// memory (env.mem, odin.js's WasmMemoryInterface: loadString / loadBytes) and, once instantiated,
// the wasm's exports (env.exports()), so they can call the app's @(export) procs. `semantics`
// mirrors what the canvases draw as invisible elements (semSync).
async function start(opts) {
	semanticsOn = !!opts.semantics;
	// The wasm downloads (and compiles, see instantiate) while the assets load.
	const wasm = fetch(opts.wasm);
	const loaded = loadAssets();

	mem = new odin.WasmMemoryInterface();
	mem.setIntSize(4);
	const all = odin.setupDefaultImports(mem);
	if (opts.devLog) {
		const write = all.odin_env.write;
		all.odin_env.write = (fd, p, n) => { write(fd, p, n); devLog(mem.loadString(p, n)); };
		window.addEventListener("error", (e) => devLog(`nv: ${e.message} (${e.filename}:${e.lineno})\n`));
		window.addEventListener("unhandledrejection", (e) => devLog(`nv: ${e.reason}\n`));
	}
	if (opts.imports) Object.assign(all, opts.imports({mem, exports: () => ex}));
	all.nv = imports;

	const {instance} = await instantiate(wasm, all);
	await loaded; // main reads them (asset_read)
	ex = instance.exports;
	mem.setExports(ex);
	if (ex.memory) mem.setMemory(ex.memory);

	history.replaceState({nv: 0}, "");
	window.addEventListener("popstate", onPopState);
	darkQuery.addEventListener("change", () => event(EV.THEME, 0, 0));

	// main runs nv.run, which builds the root page and returns; the app then lives on events.
	// _end (the runtime's teardown) is never called: the page is the process.
	ex._start();
}

// liveElements: the ids nv holds, for spotting a leak from the console (it returns to the same
// number after a push and pop).
window.nv = {start, adopt, prefetch, liveElements: () => els.length - 1 - freeIds.length};

})();
