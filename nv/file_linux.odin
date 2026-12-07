#+build linux:default
#+private
package nv

// Linux file dialogs: GtkFileChooserNative (GTK 3.20 and every 4.x; the desktop portal under a sandbox),
// modal to the window, with a filter by suffix. The file is read or written once the user
// answered; the dialog is unreferenced from an idle, outside its own "response" emission.

import "core:strings"

@(private) GTK_FILE_CHOOSER_ACTION_OPEN :: i32(0)
@(private) GTK_FILE_CHOOSER_ACTION_SAVE :: i32(1)
@(private) GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER :: i32(2)
@(private) GTK_RESPONSE_ACCEPT          :: i32(-3)

@(private)
_file_open :: proc(r: ^File_Request) {
	file_chooser_show(r, GTK_FILE_CHOOSER_ACTION_OPEN)
}

@(private)
_file_save :: proc(r: ^File_Request) {
	file_chooser_show(r, GTK_FILE_CHOOSER_ACTION_SAVE)
}

@(private)
_folder_open :: proc(r: ^File_Request) {
	file_chooser_show(r, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER)
}

@(private)
file_chooser_show :: proc(r: ^File_Request, action: i32) {
	title := strings.clone_to_cstring(r.title, context.temp_allocator)
	dialog := gtk_file_chooser_native_new(title, g_linux.window, action, nil, nil)
	if len(r.extensions) > 0 {
		filter := gtk_file_filter_new()
		gtk_file_filter_set_name(filter, strings.clone_to_cstring(strings.join(r.extensions, ", ", context.temp_allocator), context.temp_allocator))
		for e in r.extensions do gx_file_filter_add_extension(filter, e)
		gtk_file_chooser_add_filter(dialog, filter) // takes it
	}
	if r.save && r.name != "" do gtk_file_chooser_set_current_name(dialog, strings.clone_to_cstring(r.name, context.temp_allocator))
	if r.save do gx_file_chooser_confirm_overwrite(dialog)
	gtk_native_dialog_set_modal(dialog, true)
	g_signal_connect(dialog, "response", rawptr(file_chooser_response), r)
	r.native = dialog
	gtk_native_dialog_show(dialog)
}

@(private)
file_chooser_response :: proc "c" (dialog: rawptr, response: i32, user: gpointer) {
	r := (^File_Request)(user)
	context = r.ctx
	status := File_Status.Cancelled
	if response == GTK_RESPONSE_ACCEPT {
		status = .Failed
		if file := gtk_file_chooser_get_file(dialog); file != nil {
			if p := g_file_get_path(file); p != nil {
				path := string(p)
				if r.folder || r.location {
					file_set_result(r, path)
					status = .Ok
				} else if r.save {
					if file_write_to(r, path) {
						file_set_result(r, path)
						status = .Ok
					}
				} else if data, ok := file_read_from(r, path); ok {
					file_set_result(r, path, data)
					status = .Ok
				}
				g_free(rawptr(p))
			}
			g_object_unref(file)
		}
	}
	g_idle_add_full(GDK_PRIORITY_REDRAW, unref_widget_idle, dialog, nil)
	file_notify(r, status)
}

@(private)
_file_publish :: proc(r: ^Publish_Request) {
	file_publish_copy(r)
}
