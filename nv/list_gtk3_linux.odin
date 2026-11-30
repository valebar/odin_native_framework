#+build linux:default
#+private
package nv

// Linux list backend (GTK 3): a GtkTreeView in a GtkScrolledWindow over "NVTreeModel", a GObject
// type registered at runtime that implements GtkTreeModel as a flat list of row indices. The tree
// is in fixed-height mode, so it never measures more than one row (it would otherwise call
// list_item for every row), and it draws a row through one cell data func that asks list_item for
// the row's title and subtitle, two text renderers stacked in the column. The model answers from
// the count it last reported (Tree_Data.known), never from the app: GTK walks it while it builds
// its tree. GTK 3 has no row widgets, so cells_created stays 0 (as on Windows).
//
// A tree view selects its cursor row when it takes the focus, and puts the cursor on row 0 when it
// has none; the cursor is parked with selection off (list_park_cursor), so only a click or the
// keyboard selects, as on the other platforms.

import "core:strings"

_ :: strings

when NV_GTK == 3 {

// GtkTreeModelIface (gtktreemodel.h, 64-bit): the signals' class closures, then the vfuncs.
GtkTreeModelIface :: struct {
	g_iface:         [2]GType,
	_:               [5]rawptr, // row_changed, row_inserted, row_has_child_toggled, row_deleted, rows_reordered
	get_flags:       proc "c" (model: rawptr) -> i32,
	get_n_columns:   proc "c" (model: rawptr) -> i32,
	get_column_type: proc "c" (model: rawptr, index: i32) -> GType,
	get_iter:        proc "c" (model: rawptr, iter: ^GtkTreeIter, path: rawptr) -> gboolean,
	get_path:        proc "c" (model: rawptr, iter: ^GtkTreeIter) -> rawptr,
	get_value:       proc "c" (model: rawptr, iter: ^GtkTreeIter, column: i32, value: rawptr),
	iter_next:       proc "c" (model: rawptr, iter: ^GtkTreeIter) -> gboolean,
	iter_previous:   proc "c" (model: rawptr, iter: ^GtkTreeIter) -> gboolean,
	iter_children:   proc "c" (model: rawptr, iter, parent: ^GtkTreeIter) -> gboolean,
	iter_has_child:  proc "c" (model: rawptr, iter: ^GtkTreeIter) -> gboolean,
	iter_n_children: proc "c" (model: rawptr, iter: ^GtkTreeIter) -> i32,
	iter_nth_child:  proc "c" (model: rawptr, iter, parent: ^GtkTreeIter, n: i32) -> gboolean,
	iter_parent:     proc "c" (model: rawptr, iter, child: ^GtkTreeIter) -> gboolean,
	ref_node:        rawptr,
	unref_node:      rawptr,
}
#assert(size_of(GtkTreeModelIface) == 176)
#assert(offset_of(GtkTreeModelIface, get_flags) == 56)
#assert(offset_of(GtkTreeModelIface, iter_parent) == 152)

GtkTreeIter :: struct {
	stamp:                            i32,
	user_data, user_data2, user_data3: rawptr, // user_data: the row index
}

@(private = "file") GTK_TREE_MODEL_LIST_ONLY :: i32(2)
@(private = "file") G_TYPE_STRING            :: GType(16 << 2)
@(private = "file") GTK_SELECTION_NONE       :: i32(0)
@(private = "file") GTK_SELECTION_SINGLE     :: i32(1)
@(private = "file") GTK_TREE_VIEW_COLUMN_FIXED :: i32(2)
@(private = "file") GTK_POLICY_AUTOMATIC     :: i32(1)
@(private = "file") GTK_POLICY_NEVER         :: i32(2)
@(private = "file") TREE_STAMP               :: i32(0x4e56)

// After the GObject fields of a model instance.
Tree_Data :: struct {
	h:               ^List_Handle,
	known:           i32, // the row count last reported to the tree
	tree:            ^GtkWidget,
	selection:       rawptr,
	title, subtitle: rawptr, // the two GtkCellRendererTexts
}

@(private = "file") g_tree_type:   GType
@(private = "file") g_tree_offset: guint

tree_data :: #force_inline proc "contextless" (model: rawptr) -> ^Tree_Data {
	return (^Tree_Data)(uintptr(model) + uintptr(g_tree_offset))
}

_list_init :: proc(h: ^List_Handle) {
	model := tree_model_new()
	scope_on_dispose(unref_widget, model) // ours: the tree drops its own as it goes
	d := tree_data(model)
	d.h = h
	d.known = i32(list_count(h))

	tree := gtk_tree_view_new_with_model(model)
	gtk_tree_view_set_headers_visible(tree, false)
	gtk_tree_view_set_enable_search(tree, false) // GTK 4's list has no type-ahead
	gtk_tree_view_set_fixed_height_mode(tree, true)

	// The two renderers share the row: half each, title at the bottom of its half and subtitle at
	// the top of its own, so the pair sits in the middle (GTK 4's cell does the same).
	vsep: i32
	gtk_widget_style_get(tree, "vertical-separator", &vsep, nil)
	height := i32(h.list.item_height > 0 ? h.list.item_height : 44) - vsep
	height = max(height, 2)
	d.title = tree_renderer(h.list.title_style, true, height / 2, 1)
	d.subtitle = tree_renderer(h.list.subtitle_style, false, height - height / 2, 0)

	area := gtk_cell_area_box_new()
	gtk_orientable_set_orientation(area, .Vertical)
	gtk_cell_area_box_pack_start(area, d.title, false, false, false)
	gtk_cell_area_box_pack_start(area, d.subtitle, false, false, false)
	column := gtk_tree_view_column_new_with_area(area)
	gtk_tree_view_column_set_sizing(column, GTK_TREE_VIEW_COLUMN_FIXED) // fixed-height mode wants it
	gtk_tree_view_column_set_expand(column, true)
	gtk_tree_view_column_set_cell_data_func(column, d.title, rawptr(tree_cell_data), model, nil)
	gtk_tree_view_append_column(tree, column)

	d.selection = gtk_tree_view_get_selection(tree)
	gtk_tree_selection_set_mode(d.selection, GTK_SELECTION_SINGLE)
	g_signal_connect(d.selection, "changed", rawptr(on_tree_selection_changed), model)
	d.tree = tree
	list_park_cursor(d)

	scroll := gtk_scrolled_window_new(nil, nil)
	gtk_scrolled_window_set_policy(scroll, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC) // rows ellipsize to the width
	gtk_container_add(scroll, tree)
	gtk_widget_set_hexpand(scroll, true)
	gtk_widget_set_vexpand(scroll, true)
	gtk_widget_show(tree)
	gtk_widget_show(scroll)

	h.root = View(scroll)
	h.table = tree
	h.data_source = model
}

// The rows that stay are drawn again; the count moves one signal per row added or removed, with
// selection off meanwhile: a tree that loses its cursor row puts the cursor on another and would
// select it. From no rows, the model goes back in whole (one pass instead of a signal per row).
_list_reload :: proc(h: ^List_Handle) {
	d := tree_data(h.data_source)
	n := i32(list_count(h))
	gtk_tree_selection_set_mode(d.selection, GTK_SELECTION_NONE) // unselects too, as GTK 4's reload does
	if d.known == 0 {
		gtk_tree_view_set_model(d.tree, nil)
		d.known = n
		gtk_tree_view_set_model(d.tree, h.data_source)
	} else {
		for d.known > n {
			d.known -= 1
			path := tree_path(d.known)
			gtk_tree_model_row_deleted(h.data_source, path)
			gtk_tree_path_free(path)
		}
		for d.known < n {
			it := GtkTreeIter{stamp = TREE_STAMP, user_data = rawptr(uintptr(d.known))}
			path := tree_path(d.known)
			d.known += 1
			gtk_tree_model_row_inserted(h.data_source, path, &it)
			gtk_tree_path_free(path)
		}
	}
	gtk_widget_queue_draw(d.tree)
	list_park_cursor(d)
}

// A cursor that selects nothing (selection off while it is set), on the first row shown so the
// view doesn't scroll; once the tree has a cursor, taking the focus selects nothing either.
@(private = "file")
list_park_cursor :: proc(d: ^Tree_Data) {
	gtk_tree_selection_set_mode(d.selection, GTK_SELECTION_NONE)
	if d.known > 0 {
		start, end: rawptr
		if gtk_tree_view_get_visible_range(d.tree, &start, &end) {
			gtk_tree_path_free(end)
		} else {
			start = tree_path(0)
		}
		gtk_tree_view_set_cursor(d.tree, start, nil, false)
		gtk_tree_path_free(start)
	}
	gtk_tree_selection_set_mode(d.selection, GTK_SELECTION_SINGLE)
}

@(private = "file")
tree_path :: proc "contextless" (index: i32) -> rawptr {
	path := gtk_tree_path_new()
	gtk_tree_path_append_index(path, index)
	return path
}

// A text renderer of a fixed height, ellipsized, 12px in from the sides like GTK 4's cell; its
// font is a Pango attribute list: the title bold, the subtitle smaller and dimmed (GTK 4's
// heading / caption + dim-label classes), with the row style over it.
@(private = "file")
tree_renderer :: proc(s: Text_Style, title: bool, height: i32, yalign: f32) -> rawptr {
	r := gtk_cell_renderer_text_new()
	gtk_cell_renderer_set_padding(r, 12, 0)
	gtk_cell_renderer_set_alignment(r, 0, yalign)
	gtk_cell_renderer_set_fixed_size(r, -1, height)
	g_object_set(r, "ellipsize", i32(PangoEllipsizeMode.End), nil)

	attrs := pango_attr_list_new()
	weight := title ? 700 : 0
	italic := s.italic
	if f := s.font; f != nil {
		pango_attr_list_insert(attrs, pango_attr_family_new(strings.clone_to_cstring(f.family, context.temp_allocator)))
		if s.weight == .Default do weight = f.weight
		italic ||= f.italic
	}
	switch s.weight {
	case .Default:
	case .Regular:  weight = 400
	case .Medium:   weight = 500
	case .Semibold: weight = 600
	case .Bold:     weight = 700
	}
	if weight > 0 do pango_attr_list_insert(attrs, pango_attr_weight_new(i32(weight)))
	if italic do pango_attr_list_insert(attrs, pango_attr_style_new(PANGO_STYLE_ITALIC))
	if s.size > 0 {
		pango_attr_list_insert(attrs, pango_attr_size_new_absolute(i32(s.size * PANGO_SCALE)))
	} else if !title {
		pango_attr_list_insert(attrs, pango_attr_scale_new(0.82))
	}
	u16_of :: proc(f: f32) -> u16 { return u16(clamp(f, 0, 1) * 65535 + 0.5) }
	if s.color.a > 0 {
		pango_attr_list_insert(attrs, pango_attr_foreground_new(u16_of(s.color.r), u16_of(s.color.g), u16_of(s.color.b)))
		pango_attr_list_insert(attrs, pango_attr_foreground_alpha_new(u16_of(s.color.a)))
	} else if !title {
		pango_attr_list_insert(attrs, pango_attr_foreground_alpha_new(u16_of(0.55))) // the theme's colour, dimmed
	}
	g_object_set(r, "attributes", attrs, nil)
	pango_attr_list_unref(attrs)
	return r
}

// The row's title and subtitle, on both renderers (the column applies every renderer's attributes
// before it draws the row, so one call per row).
@(private = "file")
tree_cell_data :: proc "c" (_, _, model: rawptr, iter: ^GtkTreeIter, _: gpointer) {
	d := tree_data(model)
	h := d.h
	context = h.ctx
	callback_enter()
	defer callback_exit()
	r := list_item(h, int(uintptr(iter.user_data)))
	g_object_set(d.title, "text", strings.clone_to_cstring(r.title, context.temp_allocator), nil)
	g_object_set(d.subtitle, "text", strings.clone_to_cstring(r.subtitle, context.temp_allocator), nil)
}

@(private = "file")
on_tree_selection_changed :: proc "c" (selection: rawptr, model: gpointer) {
	h := tree_data(model).h
	context = h.ctx
	callback_enter()
	defer callback_exit()
	if h.list.on_select == nil do return
	it: GtkTreeIter
	if gtk_tree_selection_get_selected(selection, nil, &it) do list_select(h, int(uintptr(it.user_data)))
}

@(private = "file")
tree_model_new :: proc() -> rawptr {
	if g_tree_type == 0 {
		q: GTypeQuery
		g_type_query(g_object_get_type(), &q)
		g_tree_offset = q.instance_size
		g_tree_type = g_type_register_static_simple(g_object_get_type(), "NVTreeModel",
			q.class_size, nil, q.instance_size + size_of(Tree_Data), nil, 0)
		@(static) iface := GInterfaceInfo{interface_init = tree_iface_init}
		g_type_add_interface_static(g_tree_type, gtk_tree_model_get_type(), &iface)
	}
	return g_object_new(g_tree_type, nil)
}

// Every answer comes from Tree_Data.known; an iterator is a row index.
@(private = "file")
tree_iface_init :: proc "c" (iface: gpointer, _: gpointer) {
	i := (^GtkTreeModelIface)(iface)
	i.get_flags = proc "c" (_: rawptr) -> i32 { return GTK_TREE_MODEL_LIST_ONLY }
	i.get_n_columns = proc "c" (_: rawptr) -> i32 { return 1 }
	i.get_column_type = proc "c" (_: rawptr, _: i32) -> GType { return G_TYPE_STRING }
	i.get_iter = proc "c" (model: rawptr, iter: ^GtkTreeIter, path: rawptr) -> gboolean {
		if gtk_tree_path_get_depth(path) != 1 do return false
		return tree_iter_at(model, iter, gtk_tree_path_get_indices(path)[0])
	}
	i.get_path = proc "c" (_: rawptr, iter: ^GtkTreeIter) -> rawptr {
		return tree_path(i32(uintptr(iter.user_data)))
	}
	i.get_value = proc "c" (_: rawptr, _: ^GtkTreeIter, _: i32, value: rawptr) {
		g_value_init(value, G_TYPE_STRING) // empty: only search and accessibility ask
	}
	i.iter_next = proc "c" (model: rawptr, iter: ^GtkTreeIter) -> gboolean {
		return tree_iter_at(model, iter, i32(uintptr(iter.user_data)) + 1)
	}
	i.iter_previous = proc "c" (model: rawptr, iter: ^GtkTreeIter) -> gboolean {
		return tree_iter_at(model, iter, i32(uintptr(iter.user_data)) - 1)
	}
	i.iter_children = proc "c" (model: rawptr, iter, parent: ^GtkTreeIter) -> gboolean {
		return parent == nil && tree_iter_at(model, iter, 0)
	}
	i.iter_has_child = proc "c" (_: rawptr, _: ^GtkTreeIter) -> gboolean { return false }
	i.iter_n_children = proc "c" (model: rawptr, iter: ^GtkTreeIter) -> i32 {
		return iter == nil ? tree_data(model).known : 0
	}
	i.iter_nth_child = proc "c" (model: rawptr, iter, parent: ^GtkTreeIter, n: i32) -> gboolean {
		return parent == nil && tree_iter_at(model, iter, n)
	}
	i.iter_parent = proc "c" (_: rawptr, _, _: ^GtkTreeIter) -> gboolean { return false }
}

// Points `iter` at row `index`; false (iter invalid) past the rows.
@(private = "file")
tree_iter_at :: proc "contextless" (model: rawptr, iter: ^GtkTreeIter, index: i32) -> gboolean {
	if index < 0 || index >= tree_data(model).known {
		iter.stamp = 0
		return false
	}
	iter^ = {stamp = TREE_STAMP, user_data = rawptr(uintptr(index))}
	return true
}

} // when NV_GTK == 3
