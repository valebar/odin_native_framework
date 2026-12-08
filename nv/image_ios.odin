#+build darwin:ios
#+private
package nv

// iOS image backend: a UIImageView, which the core places at its natural size. UIKit scales the
// image by contentMode and clips.

import NS "core:sys/darwin/Foundation"

// UIViewContentMode, indexed by Fit.
@(private) image_content_modes := [Fit]NS.Integer{
	.Contain = 1, // ScaleAspectFit
	.Cover   = 2, // ScaleAspectFill
	.Fill    = 0, // ScaleToFill
}

@(private)
_image_init :: proc(h: ^Image_State) {
	alloc := send(^UI_View, objc_class_object("UIImageView"), "alloc")
	view := objc_own(send(^UI_View, alloc, "initWithFrame:", NS.Rect{}))
	send(nil, view, "setContentMode:", image_content_modes[h.image.fit])
	send(nil, view, "setClipsToBounds:", NS.BOOL(true))

	h.root = View(view)
	h.view = view
	_image_set_bitmap(h)
}

@(private)
_image_set_bitmap :: proc(h: ^Image_State) {
	view := (^UI_View)(h.view)
	image: ^NS.Object
	if h.bitmap != nil do image = send(^NS.Object, UI_Image, "imageWithCGImage:", h.bitmap.native)
	send(nil, view, "setImage:", image)
}
