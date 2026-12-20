package nv

// A platform view the app made itself (an NSView* on macOS, a UIView* on iOS, a View global ref on
// Android, on the web the id `nv.adopt(element)` gave its element), for what nv has no widget of its
// own for, such as a map SDK's view. nv retains it, lays it out as a leaf of no natural size (give
// it a flex or a Container's size), and releases it when its scope ends, after on_dispose.
// The app drives the view directly, on the UI thread. Where the backend hosts none
// (native_supported false: so far Linux and Windows), the widget is an empty view.

Native :: struct {
	view:       rawptr,              // retained by nv
	on_dispose: proc(user: rawptr),  // optional: the scope ends, the view is still there
	user:       rawptr,
}

Native_Handle :: Handle(Native_State)

@(private) Native_State :: struct {
	slot:   Slot_Id,
	native: Native,
	root:   View,
}

native_create :: proc(n: Native, loc := #caller_location) -> Native_Handle {
	h := handle_new(Native_State, loc)
	h.native = n
	if native_supported() && n.view != nil {
		g_backend.native_init(h)
	} else {
		h.root = view(container_create({}, loc))
	}
	if n.on_dispose != nil do scope_on_dispose(proc(data: rawptr) {
		h := (^Native_State)(data)
		callback_enter()
		defer callback_exit()
		callback_in(h.slot, "on_dispose")
		h.native.on_dispose(h.native.user)
	}, h)
	node_new(h.root, Node_Leaf{measure = proc(n: ^Node) -> [2]f64 { return {} }, user = h, stale = true})
	return handle_of(h)
}

// Whether this platform hosts native views (else native_create gives an empty one). The widget
// tester hosts none.
native_supported :: proc() -> bool {
	return NATIVE_HOSTED && g_backend.native_init != nil
}

@(private)
native_view :: proc(handle: Native_Handle, loc := #caller_location) -> View {
	h, ok := handle_get(handle, "view", loc)
	if !ok do return nil
	return h.root
}
