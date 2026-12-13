#+build darwin
#+private
package nv

// macOS / iOS: the app's NSView / UIView itself, retained until the scope ends.

import NS "core:sys/darwin/Foundation"

NATIVE_HOSTED :: true

_native_init :: proc(h: ^Native_State) {
	view := (^NS.Object)(h.native.view)
	send(nil, view, "retain")
	h.root = View(objc_own(view))
}
