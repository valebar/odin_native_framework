#+build-project-name nv
#+build !js
package nv

import "core:slice"
import "core:testing"

@(private = "file")
leaf :: proc(w, h: f64) -> ^Node {
	n := new(Node, context.temp_allocator)
	n.kind = Node_Leaf{natural = {w, h}}
	return n
}

@(private = "file")
flex :: proc(axis: Axis, spacing: f64, children: ..Node_Child) -> ^Node {
	n := new(Node, context.temp_allocator)
	n.kind = Node_Flex{axis, spacing, slice.clone(children, context.temp_allocator)} // the variadic slice is the caller's stack
	return n
}

@(private = "file")
box :: proc(c: ^Container, child: ^Node) -> ^Node {
	n := new(Node, context.temp_allocator)
	n.kind = Node_Box{c, child}
	return n
}

@(test)
test_node_flex_weights :: proc(t: ^testing.T) {
	a, b, c := leaf(5, 5), leaf(5, 5), leaf(5, 5)
	row := flex(.Horizontal, 0, {a, 1}, {b, 2}, {c, 1})
	node_place(row, {0, 0, 100, 10})
	testing.expect_value(t, a.rect, Rect{0, 0, 25, 10})
	testing.expect_value(t, b.rect, Rect{25, 0, 50, 10})
	testing.expect_value(t, c.rect, Rect{75, 0, 25, 10})

	// Thirds of 100 with spacing: every edge meets the next one exactly and the last ends at 100.
	row = flex(.Horizontal, 3, {a, 1}, {b, 1}, {c, 1})
	node_place(row, {0, 0, 100, 10})
	testing.expect_value(t, a.rect.x + a.rect.w + 3, b.rect.x)
	testing.expect_value(t, b.rect.x + b.rect.w + 3, c.rect.x)
	testing.expect_value(t, c.rect.x + c.rect.w, 100)
}

@(test)
test_node_flex_hug_and_stretch :: proc(t: ^testing.T) {
	a, b := leaf(40, 20), leaf(10, 10)
	col := flex(.Vertical, 0, {a, 0}, {b, 1})
	node_place(col, {5, 5, 200, 300})
	testing.expect_value(t, col.rect, Rect{5, 5, 200, 300})
	testing.expect_value(t, a.rect, Rect{0, 0, 200, 20}) // in the column's own space
	testing.expect_value(t, b.rect, Rect{0, 20, 200, 280})
}

@(test)
test_node_flex_hidden :: proc(t: ^testing.T) {
	a, b, c := leaf(10, 10), leaf(10, 10), leaf(10, 10)
	b.hidden = true
	row := flex(.Horizontal, 4, {a, 0}, {b, 0}, {c, 0})
	node_place(row, {0, 0, 100, 10})
	testing.expect_value(t, a.rect, Rect{0, 0, 10, 10})
	testing.expect_value(t, b.rect, Rect{}) // never placed
	testing.expect_value(t, c.rect, Rect{14, 0, 10, 10})
	testing.expect_value(t, node_natural(row), [2]f64{24, 10})

	b.hidden = false
	node_place(row, {0, 0, 100, 10})
	testing.expect_value(t, c.rect, Rect{28, 0, 10, 10})
}

@(test)
test_node_flex_overflow :: proc(t: ^testing.T) {
	a, b, c := leaf(10, 60), leaf(10, 10), leaf(10, 60)
	col := flex(.Vertical, 0, {a, 0}, {b, 1}, {c, 0})
	node_place(col, {0, 0, 10, 100})
	testing.expect_value(t, b.rect, Rect{0, 60, 10, 0})
	testing.expect_value(t, c.rect, Rect{0, 60, 10, 60}) // past the end: the column clips it
}

@(test)
test_node_flex_natural :: proc(t: ^testing.T) {
	row := flex(.Horizontal, 4, {leaf(30, 10), 0}, {leaf(20, 15), 1})
	testing.expect_value(t, node_natural(row), [2]f64{54, 15})
	col := flex(.Vertical, 2, {row, 0}, {leaf(10, 40), 0})
	testing.expect_value(t, node_natural(col), [2]f64{54, 57})
}

@(test)
test_node_container :: proc(t: ^testing.T) {
	c := Container{margin = {1, 2, 3, 4}, border_width = 2, padding = insets_all(5)}
	child := leaf(10, 10)
	b := box(&c, child)
	testing.expect_value(t, node_natural(b), [2]f64{28, 30})
	node_place(b, {10, 10, 100, 50})
	testing.expect_value(t, b.slot, Rect{10, 10, 100, 50})
	testing.expect_value(t, b.rect, Rect{11, 12, 96, 44}) // the border box
	testing.expect_value(t, child.rect, Rect{7, 7, 82, 30})

	// A fixed size includes the border and padding but not the margin; 0 is the child's again.
	c.width, c.height = 50, 0
	testing.expect_value(t, node_natural(b), [2]f64{54, 30})
	c.width = 0
	testing.expect_value(t, node_natural(b), [2]f64{28, 30})

	// A hidden child leaves the insets; no child alike.
	child.hidden = true
	testing.expect_value(t, node_natural(b), [2]f64{18, 20})
	testing.expect_value(t, node_natural(box(&c, nil)), [2]f64{18, 20})

	// Squeezed below its insets, the child gets nothing rather than a negative size.
	child.hidden = false
	node_place(b, {0, 0, 10, 10})
	testing.expect_value(t, child.rect.w, 0)
	testing.expect_value(t, child.rect.h, 0)
}

@(test)
test_node_overlay :: proc(t: ^testing.T) {
	base := leaf(0, 0)
	fab, title, snack, free, wide := leaf(56, 56), leaf(100, 20), leaf(300, 10), leaf(500, 500), leaf(450, 20)
	o := new(Node, context.temp_allocator)
	layers := make([dynamic]Node_Layer, context.temp_allocator)
	append(&layers,
		Node_Layer{fab, {h = .End, v = .End, margin = insets_all(16), sizes = true}},
		Node_Layer{title, {h = .Center, v = .Center, sizes = true}},
		Node_Layer{snack, {h = .Fill, v = .End, margin = insets_all(8), height = 48}},
		Node_Layer{free, {h = .Start, v = .Start, width = 30, height = 40, margin = {left = 5, top = 6}}},
		Node_Layer{wide, {h = .Start, v = .End, margin = {left = 16, bottom = 16}}})
	o.kind = Node_Overlay{base, layers}
	node_place(o, {0, 0, 400, 300})
	testing.expect_value(t, base.rect, Rect{0, 0, 400, 300})
	testing.expect_value(t, fab.rect, Rect{328, 228, 56, 56})
	testing.expect_value(t, title.rect, Rect{150, 140, 100, 20})
	testing.expect_value(t, snack.rect, Rect{8, 244, 384, 48})
	testing.expect_value(t, free.rect, Rect{5, 6, 30, 40})
	testing.expect_value(t, wide.rect, Rect{16, 264, 384, 20}) // a natural size no wider than fits

	// Only `sizes` layers count, with their margins; a hidden one doesn't.
	testing.expect_value(t, node_natural(o), [2]f64{100, 88})
	fab.hidden = true
	testing.expect_value(t, node_natural(o), [2]f64{100, 20})
}

@(test)
test_node_builder :: proc(t: ^testing.T) {
	Heard :: struct {
		size:  [2]f64,
		child: ^Node,
		rect:  Rect, // the child's when `sized` ran
	}
	heard: Heard
	child := leaf(70, 30)
	heard.child = child
	n := new(Node, context.temp_allocator)
	n.kind = Node_Builder{child, proc(user: rawptr, w, h: f64) {
		heard := (^Heard)(user)
		heard.size = {w, h}
		heard.rect = heard.child.rect
	}, &heard}
	testing.expect_value(t, node_natural(n), [2]f64{70, 30})
	node_place(n, {3, 4, 200, 100})
	testing.expect_value(t, heard.size, [2]f64{200, 100})
	testing.expect_value(t, heard.rect, Rect{}) // told before the child is placed
	testing.expect_value(t, child.rect, Rect{0, 0, 200, 100})
}
