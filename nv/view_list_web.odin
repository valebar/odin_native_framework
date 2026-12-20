#+build js
#+private
package nv

// Web View_List holders: a div (nv.css: positioned, clipping, no text selection) whose rows the core
// places; a row taken out leaves the document at once, its ids go with its scope.

_holder_create :: proc() -> View {
	return web_view(web_create("div", "nv-holder"))
}

_holder_add :: proc(holder, child: View) {
	js_append(web_id(holder), web_id(child))
}

_holder_remove :: proc(holder, child: View, scope: ^Scope) {
	js_remove(web_id(child))
	scope_retire(scope)
}
