#+build linux:default
#+private
package nv

// Linux button backend: a GtkButton with a text label (and an icon before it, both in a box) and
// its "clicked" signal; the style is a CSS class on the button (theme_linux.odin). A kind other
// than Default starts from GTK's own class (Filled "suggested-action", Text and Outlined "flat")
// and gets its colours from a rule on the theme's provider shared by the buttons that look alike
// ("nv-b<N>"); insensitive, it greys out and emits no "clicked".

import "core:fmt"
import "core:strings"

// Kind rules' class numbers by kind and CSS colours.
@(private = "file") g_button_rules: map[string]int

@(private)
_button_init :: proc(h: ^Button_State) {
	b := h.button
	title := strings.clone_to_cstring(b.title, context.temp_allocator)
	button: ^GtkWidget
	if icon := gtk_icon_names[b.icon]; icon != "" {
		button = gx_button_new()
		box := gx_box_new(.Horizontal, 6)
		img := gx_image_new_from_icon_name(icon)
		gx_image_set_pixel_size(img, 16)
		label := gx_label_new(title)
		gx_box_append(box, img)
		gx_box_append(box, label)
		gtk_widget_set_halign(box, .Center)
		gx_button_set_child(button, box)
		h.target = label // the title, for _button_update
	} else {
		button = gx_button_new_with_label(title)
	}
	g_signal_connect(button, "clicked", rawptr(on_button_clicked), h)
	style_widget(button, b.style)
	if b.kind == .Default && g_theme.accent.a > 0 do gx_add_css_class(button, "nv-accent")
	if b.kind != .Default || b.color.a > 0 do button_style_kind(button, b)

	h.root = View(button)
	h.control = button
}

// The kind's classes and the class of its colour rule (added to the theme's provider when new).
@(private = "file")
button_style_kind :: proc(button: ^GtkWidget, b: Button) {
	switch b.kind {
	case .Default:
	case .Filled:   gx_add_css_class(button, "suggested-action")
	case .Text:     gx_add_css_class(button, "flat")
	case .Outlined: gx_add_css_class(button, "flat")
	}
	if b.kind != .Default do gx_add_css_class(button, "nv-kind") // NV_CSS: kept out of a light dialog's grey
	accent := g_theme.accent.a > 0 ? css_color(g_theme.accent) : "@theme_selected_bg_color"
	color := b.color.a > 0 ? css_color(b.color) : accent
	text := b.style.color.a > 0 ? css_color(b.style.color) : b.kind == .Filled ? "white" : color
	key := fmt.tprintf("%v %s %s", b.kind, color, text)
	index, found := g_button_rules[key]
	if !found {
		index = len(g_button_rules)
		g_button_rules[strings.clone(key)] = index
		r := &g_theme_linux.rules
		c := fmt.tprintf("button.nv-b%d", index)
		switch b.kind {
		case .Default, .Text:
			fmt.sbprintf(r, "%s {{ color: %s; }}\n", c, text)
		case .Filled:
			fmt.sbprintf(r, "%s {{ background-image: none; background-color: %s; color: %s; border-color: transparent; box-shadow: none; text-shadow: none; }}\n", c, color, text)
			fmt.sbprintf(r, "%s:hover {{ background-color: mix(%s, white, 0.1); }}\n", c, color)
			fmt.sbprintf(r, "%s:active {{ background-color: shade(%s, 0.85); }}\n", c, color)
		case .Outlined:
			fmt.sbprintf(r, "%s {{ background-image: none; background-color: transparent; color: %s; border: 1px solid %s; box-shadow: none; text-shadow: none; }}\n", c, text, color)
			fmt.sbprintf(r, "%s:hover {{ background-color: alpha(%s, 0.08); }}\n", c, color)
			fmt.sbprintf(r, "%s:active {{ background-color: alpha(%s, 0.16); }}\n", c, color)
		}
		// Greyed like Material's disabled buttons; after the states above, which it overrides.
		if b.kind != .Default {
			fmt.sbprintf(r, "%s:disabled {{ background-image: none; color: alpha(@theme_fg_color, 0.38); box-shadow: none; }}\n", c)
			if b.kind == .Filled do fmt.sbprintf(r, "%s:disabled {{ background-color: alpha(@theme_fg_color, 0.12); }}\n", c)
			if b.kind == .Outlined do fmt.sbprintf(r, "%s:disabled {{ background-color: transparent; border-color: alpha(@theme_fg_color, 0.12); }}\n", c)
		} else {
			fmt.sbprintf(r, "%s:disabled {{ color: alpha(@theme_fg_color, 0.38); }}\n", c)
		}
		theme_css_reload()
	}
	gx_add_css_class(button, fmt.ctprintf("nv-b%d", index))
}

@(private)
_button_update :: proc(h: ^Button_State, parts: Button_Parts) {
	if .Title in parts {
		title := strings.clone_to_cstring(h.button.title, context.temp_allocator)
		if h.target != nil do gtk_label_set_text((^GtkWidget)(h.target), title)
		else do gtk_button_set_label((^GtkWidget)(h.control), title)
	}
	if .Enabled in parts do gtk_widget_set_sensitive((^GtkWidget)(h.control), !h.disabled)
}

@(private)
on_button_clicked :: proc "c" (_: ^GtkWidget, user: gpointer) {
	h := (^Button_State)(user)
	context = h.ctx
	button_notify(h)
}
