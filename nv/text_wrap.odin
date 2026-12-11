#+private
package nv

import "core:strings"
import "core:unicode/utf8"

// The byte length of `s`'s longest prefix that fits in `width`.
Text_Fit_Proc :: proc(user: rawptr, s: string, width: f64) -> int

// `text`'s lines (slices of it) broken by words at `width`: each "\n" ends one, a word wider than
// the width breaks between characters, and the spaces at a break are dropped. For a backend that
// lays out a label's lines itself (Windows, spaced).
text_break_lines :: proc(text: string, width: f64, user: rawptr, fit: Text_Fit_Proc, allocator := context.temp_allocator) -> []string {
	out := make([dynamic]string, allocator)
	rest := text
	for para in strings.split_lines_iterator(&rest) {
		p := para
		for {
			n := fit(user, p, width)
			if n >= len(p) {
				append(&out, p)
				break
			}
			cut := n
			if p[n] != ' ' {
				if k := strings.last_index_byte(p[:n], ' '); k > 0 && strings.trim_right(p[:k], " ") != "" {
					cut = k
				} else {
					_, first := utf8.decode_rune_in_string(p)
					cut = max(n, first) // one character at least
				}
			}
			append(&out, strings.trim_right(p[:cut], " "))
			p = strings.trim_left(p[cut:], " ")
			if p == "" do break
		}
	}
	if len(out) == 0 do append(&out, "")
	return out[:]
}
