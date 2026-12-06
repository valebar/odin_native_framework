#+build js
#+private
package nv

// Web cursors: the canvas element's style.cursor by its CSS name, from nv.js's mouse pointermove
// (a held button's too: the canvas has the pointer captured) and pointerleave (nv_web_cursor).

_canvas_cursor :: proc(h: ^Canvas_Handle, c: Cursor, over: bool) {
	css := ""
	switch c {
	case .Default:       css = ""
	case .Click:         css = "pointer"
	case .Text:          css = "text"
	case .Grab:          css = "grab"
	case .Grabbing:      css = "grabbing"
	case .Resize_Column: css = "col-resize"
	case .Resize_Row:    css = "row-resize"
	case .Forbidden:     css = "not-allowed"
	}
	js_style(Web_Id(uintptr(h.view)), "cursor", css)
}
