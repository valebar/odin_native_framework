#+build darwin:ios, linux:android
#+private
package nv

// No mouse cursor on iOS and Android (an iPad's pointer is not handled).

_canvas_cursor :: proc(h: ^Canvas_Handle, c: Cursor, over: bool) {}
