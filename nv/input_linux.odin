#+build linux:default
#+private
package nv

// Linux input backend: a GtkEntry. "changed" reports every edit (including a programmatic set,
// muted by h.silent) and "activate" is Enter. `lines` > 1: a wrapping GtkTextView (Return inserts
// a newline) in a framed GtkScrolledWindow `lines` lines high, its buffer's "changed" the edits
// and a dim label over the empty text the placeholder.

import "core:strings"

@(private)
_input_init :: proc(h: ^Input_State) {
	if input_multi(h) {
		input_multi_init(h)
		return
	}
	entry := gx_entry_new()
	gx_entry_set_text(entry, strings.clone_to_cstring(h.input.text, context.temp_allocator))
	if h.input.placeholder != "" {
		gtk_entry_set_placeholder_text(entry, strings.clone_to_cstring(h.input.placeholder, context.temp_allocator))
	}
	style_widget(entry, h.input.style)
	if h.input.plain {
		gtk_entry_set_has_frame(entry, false) // the theme's flat entry
		gx_add_css_class(entry, "nv-plain") // without its focus ring
	}
	input_keyboard(entry, h.input)
	g_signal_connect(entry, "changed", rawptr(on_input_changed), h)
	g_signal_connect(entry, "activate", rawptr(on_input_activate), h)

	h.root = View(entry)
	h.field = entry
}

@(private)
_input_text :: proc(h: ^Input_State, allocator := context.allocator) -> string {
	if input_multi(h) {
		s, e: GtkTextIter
		buf := gtk_text_view_get_buffer((^GtkWidget)(h.field))
		gtk_text_buffer_get_bounds(buf, &s, &e)
		text := gtk_text_buffer_get_text(buf, &s, &e, false)
		defer g_free(rawptr(text))
		return strings.clone_from_cstring(text, allocator)
	}
	return strings.clone_from_cstring(gx_entry_get_text((^GtkWidget)(h.field)), allocator)
}

@(private)
_input_set_text :: proc(h: ^Input_State, text: string) {
	c := strings.clone_to_cstring(text, context.temp_allocator)
	if input_multi(h) do gtk_text_buffer_set_text(gtk_text_view_get_buffer((^GtkWidget)(h.field)), c, -1)
	else do gx_entry_set_text((^GtkWidget)(h.field), c)
}

@(private = "file")
input_multi :: #force_inline proc "contextless" (h: ^Input_State) -> bool {
	return h.input.lines > 1 && !h.input.secure
}

// The text's padding inside the frame, as an entry's.
@(private = "file") MULTI_PAD_X :: 8
@(private = "file") MULTI_PAD_Y :: 6
@(private = "file") POLICY_AUTOMATIC :: i32(1) // GtkPolicyType
@(private = "file") POLICY_NEVER     :: i32(2)

@(private = "file")
input_multi_init :: proc(h: ^Input_State) {
	tv := gtk_text_view_new()
	gx_show(tv)
	gtk_text_view_set_wrap_mode(tv, GTK_WRAP_WORD_CHAR)
	gtk_text_view_set_accepts_tab(tv, false) // Tab moves the focus, as from an entry
	gtk_text_view_set_left_margin(tv, MULTI_PAD_X)
	gtk_text_view_set_right_margin(tv, MULTI_PAD_X)
	gtk_text_view_set_top_margin(tv, MULTI_PAD_Y)
	gtk_text_view_set_bottom_margin(tv, MULTI_PAD_Y)
	if h.input.keyboard == .Sentences do gtk_text_view_set_input_hints(tv, GTK_INPUT_HINT_UPPERCASE_SENTENCES)
	style_widget(tv, h.input.style)
	buf := gtk_text_view_get_buffer(tv)
	gtk_text_buffer_set_text(buf, strings.clone_to_cstring(h.input.text, context.temp_allocator), -1)

	sw := gx_scrolled_window_new()
	gtk_scrolled_window_set_policy(sw, POLICY_NEVER, POLICY_AUTOMATIC)
	gx_scrolled_window_set_child(sw, tv)
	if !h.input.plain do gx_scrolled_window_set_frame(sw)
	// `lines` lines of the view's font: the natural height, which the content never grows.
	theme_css_flush() // the style class's font
	layout := gtk_widget_create_pango_layout(tv, "Ag")
	lw, lh: i32
	pango_layout_get_pixel_size(layout, &lw, &lh)
	g_object_unref(layout)
	gtk_scrolled_window_set_min_content_height(sw, i32(h.input.lines) * lh + 2 * MULTI_PAD_Y)

	if h.input.placeholder != "" {
		l := gx_label_new(strings.clone_to_cstring(h.input.placeholder, context.temp_allocator))
		gx_add_css_class(l, "dim-label")
		gx_widget_set_can_target(l, false) // a click goes to the text
		style_widget(l, h.input.style)
		gx_text_view_add_child(tv, l, MULTI_PAD_X, MULTI_PAD_Y)
		gtk_widget_set_visible(l, h.input.text == "")
		h.delegate = l
	}
	g_signal_connect(buf, "changed", rawptr(on_input_buffer_changed), h)
	h.root = View(sw)
	h.field = tv
}

@(private = "file")
on_input_buffer_changed :: proc "c" (buf: rawptr, user: gpointer) {
	h := (^Input_State)(user)
	context = h.ctx
	if h.delegate != nil do gtk_widget_set_visible((^GtkWidget)(h.delegate), gtk_text_buffer_get_char_count(buf) == 0)
	input_notify(h, h.input.on_change)
}

@(private)
on_input_changed :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Input_State)(user)
	context = h.ctx
	input_notify(h, h.input.on_change)
}

@(private)
on_input_activate :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Input_State)(user)
	context = h.ctx
	input_notify(h, h.input.on_submit)
}

// The purpose and hints only steer an on-screen keyboard (GTK filters nothing); .Text sets none.
@(private)
input_keyboard :: proc(entry: ^GtkWidget, i: Input) {
	numeric := i.keyboard == .Number || i.keyboard == .Signed_Number || i.keyboard == .Decimal
	if i.secure {
		gtk_entry_set_visibility(entry, false)
		gtk_entry_set_input_purpose(entry, numeric ? GTK_INPUT_PURPOSE_PIN : GTK_INPUT_PURPOSE_PASSWORD)
		return
	}
	#partial switch i.keyboard {
	case .Sentences:     gtk_entry_set_input_hints(entry, GTK_INPUT_HINT_UPPERCASE_SENTENCES)
	case .Number:        gtk_entry_set_input_purpose(entry, GTK_INPUT_PURPOSE_DIGITS)
	case .Signed_Number, .Decimal: gtk_entry_set_input_purpose(entry, GTK_INPUT_PURPOSE_NUMBER)
	}
}

// A GtkEntry selects all on grab_focus; without select_all the caret goes to the end instead.
@(private)
_input_focus :: proc(h: ^Input_State, select_all: bool) {
	if input_multi(h) {
		tv := (^GtkWidget)(h.field)
		buf := gtk_text_view_get_buffer(tv)
		s, e: GtkTextIter
		gtk_text_buffer_get_bounds(buf, &s, &e)
		gtk_widget_grab_focus(tv)
		if select_all do gtk_text_buffer_select_range(buf, &s, &e)
		else do gtk_text_buffer_place_cursor(buf, &e)
		return
	}
	entry := (^GtkWidget)(h.field)
	if select_all {
		gtk_widget_grab_focus(entry)
		gtk_editable_select_region(entry, 0, -1)
	} else {
		gtk_entry_grab_focus_without_selecting(entry)
		gtk_editable_set_position(entry, -1)
	}
}

@(private)
_input_unfocus :: proc(h: ^Input_State) {
	linux_unfocus_within((^GtkWidget)(h.field)) // GTK 4: the focus is the entry's GtkText
}

@(private)
_input_focused :: proc(h: ^Input_State) -> bool {
	return linux_focus_within((^GtkWidget)(h.field))
}
