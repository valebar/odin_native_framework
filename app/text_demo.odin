package main

// The Text page: letter spacing and line height on a canvas, each text in the box measure_text
// gives it, then as labels, each in a red frame (a bordered Container) of the label's size. Logs
// measure_text against text_size and the spacing per character, then the labels' sizes.

import fmt "../nv/fmt"
import log "../nv/log"
import nv "../nv"

TEXT_SPACED :: "LETTERS 2"
TEXT_LINES :: [3]string{"Line height 1.5,", "three lines of it,", "each 1.5 × 15 apart"}

Text_Demo :: struct {
	logged: int, // the canvases that logged
}

push_text_demo :: proc() {
	nv.automation_enable() // the labels' frames, for the log
	nv.post_after(1000, proc(_: rawptr) {
		for e in nv.automation_snapshot(context.temp_allocator) do if e.kind == .Label && e.text != "Text" {
			log.info(fmt.tprintf("text label %q: %.2f x %.2f", e.text, e.rect[2], e.rect[3]))
		}
	}, nil)
	nv.push({title = "Text", build = text_build, user = new(Text_Demo), on_pop = proc(user: rawptr) {
		free((^Text_Demo)(user))
	}})
}

text_build :: proc(user: rawptr, page: nv.Page_Handle) -> nv.View {
	canvas := nv.canvas_create({user = user, on_draw = text_draw})
	gpu := nv.canvas_create({user = user, on_draw = text_draw, gpu = true}) // GTK's nanovg canvas; the same elsewhere
	framed :: proc(text: string, style: nv.Text_Style, wrap := false) -> nv.Flex_Child {
		l := nv.label_create({text = text, style = style, wrap = wrap})
		return {nv.view(nv.container_create({child = nv.view(l), border_color = {0.9, 0.2, 0.2, 0.8}, border_width = 1})), wrap ? 1 : 0}
	}
	gap :: proc() -> nv.Flex_Child { return {nv.view(nv.container_create({})), 1} }
	lines := TEXT_LINES
	row1 := nv.row_create({framed(TEXT_SPACED, {size = 15}), framed(TEXT_SPACED, {size = 15, letter_spacing = 2}), gap()}, spacing = 16)
	row2 := nv.row_create({
		framed(fmt.tprintf("%s\n%s\n%s", lines[0], lines[1], lines[2]), {size = 15, line_height = 1.5}),
		gap(),
	}, spacing = 16)
	row_tight := nv.row_create({framed("Tight -0.5 / 0.8", {size = 15, line_height = 0.8, letter_spacing = -0.5}), gap()})
	row_default := nv.row_create({framed("Default size\nat 1.5", {line_height = 1.5}), gap()})
	row3 := nv.row_create({framed("A wrapping label at 1.5 with spacing 1, broken at the page's width like any wrapping label.", {size = 15, line_height = 1.5, letter_spacing = 1}, wrap = true)})
	return nv.view(nv.container_create({
		padding = nv.insets_all(16),
		child = nv.view(nv.column_create({
			{nv.view(nv.container_create({child = nv.view(canvas), height = 120})), 0},
			{nv.view(nv.container_create({child = nv.view(gpu), height = 120})), 0},
			{nv.view(row1), 0},
			{nv.view(row2), 0},
			{nv.view(row_tight), 0},
			{nv.view(row_default), 0},
			{nv.view(row3), 0},
			{nv.view(nv.container_create({})), 1},
		}, spacing = 12)),
	}))
}

text_draw :: proc(user: rawptr, p: ^nv.Painter, width, height: f64) {
	d := (^Text_Demo)(user)
	pal := nv.theme_palette()
	box :: proc(p: ^nv.Painter, x, y, w, h: f64) {
		nv.stroke_rect(p, x, y, w, h, {0.9, 0.2, 0.2, 0.8}, 1)
	}
	plain := nv.Text_Style{size = 15}
	spaced := nv.Text_Style{size = 15, letter_spacing = 2}
	pw, ph := nv.measure_text(p, TEXT_SPACED, plain)
	nv.draw_text(p, TEXT_SPACED, 0, 0, plain)
	box(p, 0, 0, pw, ph)
	sw, sh := nv.measure_text(p, TEXT_SPACED, spaced)
	nv.draw_text(p, TEXT_SPACED, pw + 16, 0, spaced)
	box(p, pw + 16, 0, sw, sh)

	tall := nv.Text_Style{size = 15, line_height = 1.5}
	y := ph + 16
	lw, lh: f64
	for line, i in TEXT_LINES {
		w, h := nv.measure_text(p, line, tall)
		nv.draw_text(p, line, 6, y + f64(i) * h, tall)
		nv.fill_rect(p, 0, y + f64(i) * h, 4, h, i % 2 == 0 ? pal.accent : pal.separator)
		lw, lh = max(lw, w + 6), h
	}
	box(p, 0, y, lw, 3 * lh)

	// Tight: 0.8 lines overlap their natural box; the rotated one turns about its box's top left.
	tight := nv.Text_Style{size = 15, line_height = 0.8, letter_spacing = -0.5}
	tw, th := nv.measure_text(p, "Tight -0.5 / 0.8", tight)
	nv.draw_text(p, "Tight -0.5 / 0.8", lw + 24, y, tight)
	box(p, lw + 24, y, tw, th)
	rw, rh := nv.measure_text(p, "Turned", spaced)
	nv.draw_text_rotated(p, "Turned", lw + 24, y + th + 8 + rw, -1.5707963, spaced)
	box(p, lw + 24, y + th + 8, rh, rw)

	if d.logged < 2 {
		d.logged += 1
		n := f64(len(TEXT_SPACED))
		tsw, tsh := nv.text_size(TEXT_SPACED, spaced)
		lsw, lsh := nv.text_size(TEXT_LINES[0], tall)
		l0w, _ := nv.measure_text(p, TEXT_LINES[0], tall)
		log.info(fmt.tprintf("text: plain %.2f x %.2f, spaced %.2f x %.2f (+%.3f a char), text_size %.2f x %.2f", pw, ph, sw, sh, (sw - pw) / n, tsw, tsh))
		log.info(fmt.tprintf("text: line 1.5 measure %.2f x %.2f, text_size %.2f x %.2f; tight %.2f x %.2f", l0w, lh, lsw, lsh, tw, th))
	}
}
