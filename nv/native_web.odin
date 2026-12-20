#+build js
#+private
package nv

// The web: an element the app made and gave nv with `nv.adopt(element)` (nv.js), placed like nv's
// own and removed when the scope ends.

NATIVE_HOSTED :: true

_native_init :: proc(h: ^Native_State) {
	id := Web_Id(uintptr(h.native.view))
	h.root = web_view(id)
	scope_on_dispose(web_release, rawptr(uintptr(id))) // after the app's on_dispose: disposers run newest first
}
