#+build !windows
#+private
package nv

_send_open_file :: proc(path: string) -> bool {
	return false
}
