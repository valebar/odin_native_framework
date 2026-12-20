#+build !darwin
#+build !linux:android
#+build !js
#+private
package nv

// No native views here yet: an empty one stands in.

NATIVE_HOSTED :: false

_native_init :: proc(h: ^Native_State) {
	h.root = view(container_create({}))
}
