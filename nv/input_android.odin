#+build linux:android
#+private
package nv

// Android input backend: a single-line EditText with a Done action key. nv.NvInputListener
// (Java shim) forwards its TextWatcher and OnEditorActionListener callbacks. setText also fires
// the TextWatcher, which h.silent mutes. `lines` > 1: a multi-line EditText `lines` high, text
// at the top, without the action listener, so Enter (soft or hardware) inserts a newline.

@(private) ANDROID_IME_ACTION_DONE :: 6 // EditorInfo.IME_ACTION_DONE

// android.text.InputType
@(private) ANDROID_TYPE_CLASS_TEXT               :: 0x1
@(private) ANDROID_TYPE_CLASS_NUMBER             :: 0x2
@(private) ANDROID_TYPE_TEXT_FLAG_CAP_SENTENCES  :: 0x4000
@(private) ANDROID_TYPE_TEXT_FLAG_MULTI_LINE     :: 0x20000
@(private) ANDROID_TYPE_TEXT_VARIATION_PASSWORD  :: 0x80
@(private) ANDROID_TYPE_NUMBER_FLAG_SIGNED       :: 0x1000
@(private) ANDROID_TYPE_NUMBER_FLAG_DECIMAL      :: 0x2000
@(private) ANDROID_TYPE_NUMBER_VARIATION_PASSWORD :: 0x10

// The field's inputType; 0 keeps EditText's own (plain text). Decimal has no sign, like iOS's
// decimal pad.
@(private)
android_input_type :: proc "contextless" (i: Input) -> int {
	t := 0
	switch i.keyboard {
	case .Text:          if i.secure do t = ANDROID_TYPE_CLASS_TEXT
	case .Sentences:     t = ANDROID_TYPE_CLASS_TEXT | ANDROID_TYPE_TEXT_FLAG_CAP_SENTENCES
	case .Number:        t = ANDROID_TYPE_CLASS_NUMBER
	case .Signed_Number: t = ANDROID_TYPE_CLASS_NUMBER | ANDROID_TYPE_NUMBER_FLAG_SIGNED
	case .Decimal:       t = ANDROID_TYPE_CLASS_NUMBER | ANDROID_TYPE_NUMBER_FLAG_DECIMAL
	}
	if i.secure do t |= (t & ANDROID_TYPE_CLASS_NUMBER) != 0 ? ANDROID_TYPE_NUMBER_VARIATION_PASSWORD : ANDROID_TYPE_TEXT_VARIATION_PASSWORD
	return t
}

@(private)
_input_init :: proc(h: ^Input_State) {
	env := g_android.env

	et := edit_text_new(env, g_android.activity)
	t := android_input_type(h.input)
	multi := h.input.lines > 1 && !h.input.secure && t & ANDROID_TYPE_CLASS_NUMBER == 0
	if multi {
		text_view_set_input_type(env, et, t | ANDROID_TYPE_CLASS_TEXT | ANDROID_TYPE_TEXT_FLAG_MULTI_LINE)
		text_view_set_lines(env, et, h.input.lines)
		text_view_set_gravity(env, et, 0x30 | 0x00800003) // top, start
	} else {
		text_view_set_single_line(env, et)
		// After setSingleLine, whose transformation would undo the password's; before the style,
		// since a password type sets a monospace typeface.
		if t != 0 do text_view_set_input_type(env, et, t)
		text_view_set_ime_options(env, et, ANDROID_IME_ACTION_DONE)
	}
	text_view_set_text(env, et, h.input.text)
	if h.input.placeholder != "" do text_view_set_hint(env, et, h.input.placeholder)
	android_style_text(env, et, h.input.style)
	android_tint_accent(env, et)
	if h.input.plain {
		view_set_background(env, et, nil) // no underline (nor its padding)
	} else if !multi {
		input_tight_background(env, et)
	}

	listener := nv_input_listener_new(env, i64(uintptr(h)))
	text_view_add_text_changed_listener(env, et, listener)
	if !multi do text_view_set_on_editor_action_listener(env, et, listener) // a hardware Enter would submit

	h.root = View(android_own_ref(env, et))
	h.field = rawptr(h.root)
	h.delegate = rawptr(android_own_ref(env, listener))
	jni_delete_local_ref(env, listener)
	jni_delete_local_ref(env, et)
}

// The theme's underline without its 10 dp top / 7 dp bottom insets, at the bottom edge like
// Flutter's: in a frame under ~48 dp the field would scroll its text up out of sight.
@(private = "file")
input_tight_background :: proc "contextless" (env: JNI_Env, et: jobject) {
	bg := view_get_background(env, et)
	if bg == nil do return
	defer jni_delete_local_ref(env, bg)
	if !jni_is_instance_of(env, bg, jni_class_ref(env, &jc_drawable_wrapper)) do return
	inner := drawable_wrapper_get_drawable(env, bg)
	if inner == nil do return
	defer jni_delete_local_ref(env, inner)
	side := android_dp(4)
	tight := inset_drawable_new(env, inner, side, 0, side, 0)
	defer jni_delete_local_ref(env, tight)
	view_set_background(env, et, tight)
}

@(private)
_input_text :: proc(h: ^Input_State, allocator := context.allocator) -> string {
	env := g_android.env
	editable := edit_text_get_text(env, jobject(h.field))
	s := object_to_string(env, editable)
	text := jni_string_clone(env, s, allocator)
	jni_delete_local_ref(env, s)
	jni_delete_local_ref(env, editable)
	return text
}

@(private)
_input_set_text :: proc(h: ^Input_State, text: string) {
	text_view_set_text(g_android.env, jobject(h.field), text)
}

@(export, link_name="Java_nv_NvInputListener_nativeOnChange")
jni_input_on_change :: proc "c" (env: JNI_Env, _: jclass, handle: jlong) {
	h := (^Input_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	input_notify(h, h.input.on_change)
}

@(export, link_name="Java_nv_NvInputListener_nativeOnSubmit")
jni_input_on_submit :: proc "c" (env: JNI_Env, _: jclass, handle: jlong) {
	h := (^Input_State)(uintptr(handle))
	context = h.ctx
	g_android.env = env
	input_notify(h, h.input.on_submit)
}

// NvInputListener.focus: requestFocus, the selection and showSoftInput, posted so that a field
// added just now (a dialog's) is in the window first.
@(private)
_input_focus :: proc(h: ^Input_State, select_all: bool) {
	nv_input_listener_focus(g_android.env, jobject(h.field), select_all)
}

@(private)
_input_unfocus :: proc(h: ^Input_State) {
	nv_input_listener_blur(g_android.env, jobject(h.field))
}

@(private)
_input_focused :: proc(h: ^Input_State) -> bool {
	return nv_input_listener_focused(g_android.env, jobject(h.field))
}
