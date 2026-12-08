#+build js
#+private
package nv

// The core's layout on the web: a view's frame is inline left / top / width / height, relative to its
// parent node's view (nv.css makes the children of the layout views absolute); a leaf's natural size
// is its max-content box.

_view_place :: proc(v: View, r: Rect) {
	js_place(web_id(v), r.x, r.y, r.w, r.h)
}

_view_measure :: proc(v: View) -> [2]f64 {
	size: [2]f64
	js_measure(web_id(v), &size)
	return size
}
