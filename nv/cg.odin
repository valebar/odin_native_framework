#+build darwin
#+private
package nv

// CoreGraphics drawing shared by the macOS and iOS canvas backends. Both hand drawRect: a
// top-left-origin CGContext (the macOS view is flipped), so the primitives are identical.
// Only canvas_color differs (NSColor / UIColor); fonts come from apple_font below: the system font,
// or a loaded one (a CGFont from the bytes, sized into a CTFont, which is toll-free bridged to
// NSFont and UIFont). The image decode (ImageIO → CGImage), draw_image and the download helpers
// are shared the same way.

import "base:intrinsics"
import "base:runtime"
import "core:hash"
import "core:math"
import "core:mem"
import "core:strings"
import NS "core:sys/darwin/Foundation"

IS_IOS :: ODIN_PLATFORM_SUBTARGET_IOS

foreign import cg "system:CoreGraphics.framework"

CGContextRef :: distinct rawptr

CG_LINE_CAP_BUTT  :: i32(0)
CG_LINE_CAP_ROUND :: i32(1)
CG_LINE_JOIN_MITER :: i32(0)
CG_LINE_JOIN_ROUND :: i32(1)
CG_LINE_JOIN_BEVEL :: i32(2)

@(default_calling_convention="c")
foreign cg {
	CGContextSetRGBFillColor   :: proc(c: CGContextRef, r, g, b, a: NS.Float) ---
	CGContextSetRGBStrokeColor :: proc(c: CGContextRef, r, g, b, a: NS.Float) ---
	CGContextSetLineWidth      :: proc(c: CGContextRef, width: NS.Float) ---
	CGContextSetLineCap        :: proc(c: CGContextRef, cap: i32) ---
	CGContextSetLineJoin       :: proc(c: CGContextRef, join: i32) ---
	CGContextAddLines          :: proc(c: CGContextRef, points: [^][2]f64, count: uint) --- // CGPoint = [2]f64 (asserted below)
	CGContextStrokeLineSegments :: proc(c: CGContextRef, points: [^][2]f64, count: uint) --- // pairs of points
	CGContextClipToRect        :: proc(c: CGContextRef, rect: NS.Rect) ---
	CGContextFillRect          :: proc(c: CGContextRef, rect: NS.Rect) ---
	CGContextStrokeRectWithWidth :: proc(c: CGContextRef, rect: NS.Rect, width: NS.Float) ---
	CGContextFillEllipseInRect   :: proc(c: CGContextRef, rect: NS.Rect) ---
	CGContextStrokeEllipseInRect :: proc(c: CGContextRef, rect: NS.Rect) ---
	CGContextBeginPath         :: proc(c: CGContextRef) ---
	CGContextMoveToPoint       :: proc(c: CGContextRef, x, y: NS.Float) ---
	CGContextAddLineToPoint    :: proc(c: CGContextRef, x, y: NS.Float) ---
	CGContextAddArc            :: proc(c: CGContextRef, x, y, radius, start_angle, end_angle: NS.Float, clockwise: i32) ---
	CGContextStrokePath        :: proc(c: CGContextRef) ---
	CGContextClosePath         :: proc(c: CGContextRef) ---
	CGContextFillPath          :: proc(c: CGContextRef) --- // non-zero winding
	CGContextSaveGState        :: proc(c: CGContextRef) ---
	CGContextSetAlpha          :: proc(c: CGContextRef, alpha: NS.Float) ---
	CGContextBeginTransparencyLayer :: proc(c: CGContextRef, aux: rawptr) ---
	CGContextEndTransparencyLayer   :: proc(c: CGContextRef) ---
	CGContextRestoreGState     :: proc(c: CGContextRef) ---
	CGContextTranslateCTM      :: proc(c: CGContextRef, tx, ty: NS.Float) ---
	CGContextScaleCTM          :: proc(c: CGContextRef, sx, sy: NS.Float) ---
	CGContextRotateCTM         :: proc(c: CGContextRef, angle: NS.Float) ---
	CGContextSetInterpolationQuality :: proc(c: CGContextRef, quality: i32) ---
	CGContextDrawImage         :: proc(c: CGContextRef, rect: NS.Rect, image: CGImageRef) ---
	CGImageGetWidth            :: proc(image: CGImageRef) -> uint ---
	CGImageGetHeight           :: proc(image: CGImageRef) -> uint ---
	CGImageRelease             :: proc(image: CGImageRef) ---
	CGImageCreate              :: proc(width, height, bits_per_component, bits_per_pixel, bytes_per_row: uint, space: CGColorSpaceRef,
		bitmap_info: u32, provider: CGDataProviderRef, decode: rawptr, should_interpolate: bool, intent: i32) -> CGImageRef ---
	CGColorSpaceCreateDeviceRGB :: proc() -> CGColorSpaceRef ---
	CGColorSpaceCreateWithName :: proc(name: rawptr) -> CGColorSpaceRef ---
	CGColorSpaceRelease        :: proc(space: CGColorSpaceRef) ---
	kCGColorSpaceSRGB: rawptr // a CFStringRef
	CGDataProviderCreateWithCFData :: proc(data: ^NS.Data) -> CGDataProviderRef --- // CFDataRef: toll-free bridged
	CGDataProviderRelease          :: proc(provider: CGDataProviderRef) ---
	CGFontCreateWithDataProvider   :: proc(provider: CGDataProviderRef) -> CGFontRef ---
	CGFontRelease                  :: proc(font: CGFontRef) ---
	CGContextSetTextMatrix         :: proc(c: CGContextRef, t: CGAffineTransform) ---
	CGContextSetTextPosition       :: proc(c: CGContextRef, x, y: NS.Float) ---
	CGContextFlush                 :: proc(c: CGContextRef) ---
}

CGAffineTransform :: struct { a, b, c, d, tx, ty: NS.Float }

CGImageRef        :: distinct rawptr
CGImageSourceRef  :: distinct rawptr
CGDataProviderRef :: distinct rawptr
CGFontRef         :: distinct rawptr
CTFontRef         :: distinct rawptr
CTLineRef         :: distinct rawptr
CGColorSpaceRef   :: distinct rawptr

#assert(size_of(NS.Point) == size_of([2]f64) && NS.Float == f64)

CG_IMAGE_ALPHA_LAST :: u32(3) // kCGImageAlphaLast: RGBA, not premultiplied; default byte order

CG_INTERPOLATION_NONE :: i32(1)
CG_INTERPOLATION_HIGH :: i32(3)

foreign import imageio "system:ImageIO.framework"
foreign import coretext "system:CoreText.framework"
foreign import corefoundation "system:CoreFoundation.framework"
foreign import libsystem "system:System"

@(default_calling_convention="c")
foreign imageio {
	CGImageSourceCreateWithData     :: proc(data: ^NS.Data, options: rawptr) -> CGImageSourceRef --- // CFDataRef: toll-free bridged
	CGImageSourceCreateImageAtIndex :: proc(source: CGImageSourceRef, index: uint, options: rawptr) -> CGImageRef ---
}

@(default_calling_convention="c")
foreign coretext {
	CTFontCreateWithGraphicsFont :: proc(font: CGFontRef, size: NS.Float, mtx: rawptr, attributes: rawptr) -> CTFontRef ---
	CTLineCreateWithAttributedString :: proc(s: rawptr) -> CTLineRef --- // CFAttributedStringRef: toll-free bridged
	CTLineGetTypographicBounds :: proc(line: CTLineRef, ascent, descent, leading: ^NS.Float) -> f64 ---
	CTLineDraw :: proc(line: CTLineRef, c: CGContextRef) ---
}

@(default_calling_convention="c")
foreign corefoundation {
	CFRelease     :: proc(cf: rawptr) ---
	CFAutorelease :: proc(cf: rawptr) -> rawptr ---
	CFDataCreate  :: proc(allocator: rawptr, bytes: [^]u8, length: int) -> ^NS.Data --- // copies; CFDataRef: toll-free bridged
}

// Fonts: the bytes become a CGFont, kept for the Font's lifetime; no CTFontManager registration
// is needed to use it directly. The CTFonts made from it are cached by size (Font.extra), since
// every widget and every canvas text draw would otherwise create one.
@(private) Apple_Font_Cache :: struct {
	entries: [8]struct { size: f64, font: CTFontRef }, // retained
	n, next: int, // filled count; the slot the next eviction takes
}

@(private)
_font_load :: proc(f: ^Font, data: []u8) -> bool {
	ns_data := send(^NS.Data, NS.Data, "dataWithBytes:length:", raw_data(data), NS.UInteger(len(data)))
	provider := CGDataProviderCreateWithCFData(ns_data)
	if provider == nil do return false
	defer CGDataProviderRelease(provider)
	font := CGFontCreateWithDataProvider(provider)
	if font == nil do return false
	f.native = rawptr(font)
	f.extra = new(Apple_Font_Cache)
	return true
}

@(private)
_font_free :: proc(f: ^Font) {
	cache := (^Apple_Font_Cache)(f.extra)
	for e in cache.entries[:cache.n] do CFRelease(rawptr(e.font))
	free(cache)
	CGFontRelease(CGFontRef(f.native))
}

// A CTFont of the loaded face at `size`, usable wherever an NSFont / UIFont is. The Font's cache
// owns it; a caller that keeps it retains it (setFont: does), since the oldest of the 8 cached
// sizes is released when a ninth is made.
@(private)
ct_font :: proc "c" (f: ^Font, size: f64) -> ^NS.Object {
	cache := (^Apple_Font_Cache)(f.extra)
	for e in cache.entries[:cache.n] do if e.size == size do return (^NS.Object)(e.font)
	font := CTFontCreateWithGraphicsFont(CGFontRef(f.native), NS.Float(size), nil, nil)
	if cache.n < len(cache.entries) {
		cache.entries[cache.n] = {size, font}
		cache.n += 1
	} else {
		e := &cache.entries[cache.next]
		CFRelease(rawptr(e.font))
		e^ = {size, font}
		cache.next = (cache.next + 1) % len(cache.entries)
	}
	return (^NS.Object)(font)
}

// libdispatch: the _f variants take a function pointer instead of a block.
@(default_calling_convention="c")
foreign libsystem {
	_dispatch_main_q: u8 // dispatch_get_main_queue() is a macro for its address
	dispatch_async_f :: proc(queue: rawptr, ctx: rawptr, work: proc "c" (ctx: rawptr)) ---
	dispatch_after_f :: proc(when_: u64, queue: rawptr, ctx: rawptr, work: proc "c" (ctx: rawptr)) ---
	dispatch_time    :: proc(when_: u64, delta: i64) -> u64 --- // dispatch_time_t; DISPATCH_TIME_NOW is 0
}

// Images: ImageIO decodes into a CGImage, shared by both canvases and both image views. EXIF
// orientation is not applied.
@(private)
_bitmap_decode :: proc(b: ^Bitmap, data: []u8) -> bool {
	ns_data := send(^NS.Data, NS.Data, "dataWithBytes:length:", raw_data(data), NS.UInteger(len(data)))
	source := CGImageSourceCreateWithData(ns_data, nil)
	if source == nil do return false
	defer CFRelease(rawptr(source))
	image := CGImageSourceCreateImageAtIndex(source, 0, nil)
	if image == nil do return false
	b.native = rawptr(image)
	b.width, b.height = int(CGImageGetWidth(image)), int(CGImageGetHeight(image))
	return true
}

@(private)
_bitmap_free :: proc(b: ^Bitmap) {
	CGImageRelease(CGImageRef(b.native))
}

// Drawn into a w × h bitmap context, high quality, which becomes the image.
@(private)
_bitmap_scale :: proc(b: ^Bitmap, w, h: int) -> bool {
	space := CGColorSpaceCreateDeviceRGB()
	defer CGColorSpaceRelease(space)
	ctx := CGBitmapContextCreate(nil, uint(w), uint(h), 8, 0, space, CG_IMAGE_ALPHA_PREMULTIPLIED_LAST)
	if ctx == nil do return false
	defer CGContextRelease(ctx)
	CGContextSetInterpolationQuality(ctx, CG_INTERPOLATION_HIGH)
	CGContextDrawImage(ctx, cg_rect(0, 0, f64(w), f64(h)), CGImageRef(b.native))
	image := CGBitmapContextCreateImage(ctx)
	if image == nil do return false
	CGImageRelease(CGImageRef(b.native))
	b.native = rawptr(image)
	return true
}

// Pixels: a CGImage over a copy of them (DeviceRGB, like the canvas's SetRGB colours; straight
// alpha), which holds the provider and the data. CGImage is immutable, so a set makes another and
// releases the old: canvases draw b.native as it is, and an iOS UIImage keeps its own.
@(private)
_bitmap_rgba :: proc(b: ^Bitmap, pixels: []u8) -> bool {
	image := cg_image_rgba(b.width, b.height, pixels)
	if image == nil do return false
	if b.native != nil do CGImageRelease(CGImageRef(b.native))
	b.native = rawptr(image)
	return true
}

@(private)
cg_image_rgba :: proc "contextless" (w, h: int, pixels: []u8) -> CGImageRef {
	data := CFDataCreate(nil, raw_data(pixels), len(pixels))
	if data == nil do return nil
	defer CFRelease(data)
	provider := CGDataProviderCreateWithCFData(data)
	if provider == nil do return nil
	defer CGDataProviderRelease(provider)
	space := CGColorSpaceCreateDeviceRGB()
	defer CGColorSpaceRelease(space)
	return CGImageCreate(uint(w), uint(h), 8, 32, uint(w * 4), space, CG_IMAGE_ALPHA_LAST, provider, nil, true, 0)
}

// CGContextDrawImage draws bottom-up, so the image is flipped back inside the rect.
@(private)
_draw_image :: proc(p: ^Painter, b: ^Bitmap, x, y, w, h: f64, smooth: bool, alpha: f32) {
	ctx := CGContextRef(p.native)
	CGContextSaveGState(ctx)
	if alpha < 1 do CGContextSetAlpha(ctx, NS.Float(alpha))
	CGContextSetInterpolationQuality(ctx, smooth ? CG_INTERPOLATION_HIGH : CG_INTERPOLATION_NONE)
	CGContextTranslateCTM(ctx, NS.Float(x), NS.Float(y + h))
	CGContextScaleCTM(ctx, 1, -1)
	CGContextDrawImage(ctx, cg_rect(0, 0, w, h), CGImageRef(b.native))
	CGContextRestoreGState(ctx)
}

// Downloads: runs on the worker thread (fetch_darwin.odin), which has no autorelease pool of its
// own; allocates on the heap only. NSURLConnection's synchronous send, on that thread: the body
// (an error status's too) and the NSHTTPURLResponse's status; a response that isn't HTTP's (a
// file: URL) counts as 200. The method, headers and body as http_request gave them. Only a GET
// uses the URL cache: a cached POST goes out again with If-None-Match, which servers may refuse.
// The policy only skips the read; no-store stops the write (a body-less POST would replace the GET's),
// appended after the app's headers, since its own Cache-Control would replace it.
@(private)
_http_get :: proc(f: ^Fetch) {
	NS.scoped_autoreleasepool()
	ns_url := send(^NS.URL, NS.URL, "URLWithString:", ns_string(f.url))
	if ns_url == nil do return
	timeout := NS.TimeInterval(f.timeout_ms > 0 ? f64(f.timeout_ms) / 1000 : 60)
	is_get := f.method == "" || f.method == "GET"
	policy: NS.URLRequestCachePolicy = is_get ? .UseProtocolCachePolicy : .ReloadIgnoringLocalCacheData
	req := send(^NS.Object, objc_class_object("NSMutableURLRequest"), "requestWithURL:cachePolicy:timeoutInterval:", ns_url, policy, timeout)
	if f.user_agent != "" do send(nil, req, "setValue:forHTTPHeaderField:", ns_string(f.user_agent), ns_string("User-Agent"))
	if f.method != "" do send(nil, req, "setHTTPMethod:", ns_string(f.method))
	rest := f.headers
	for name, value in http_header_next(&rest) {
		send(nil, req, "setValue:forHTTPHeaderField:", ns_string(value), ns_string(name))
	}
	if !is_get do send(nil, req, "addValue:forHTTPHeaderField:", ns_string("no-store"), ns_string("Cache-Control"))
	if len(f.body) > 0 {
		body := send(^NS.Object, objc_class_object("NSData"), "dataWithBytes:length:", raw_data(f.body), NS.UInteger(len(f.body)))
		send(nil, req, "setHTTPBody:", body)
	}
	response: ^NS.Object
	err: ^NS.Object
	data := send(^NS.Data, objc_class_object("NSURLConnection"), "sendSynchronousRequest:returningResponse:error:", req, &response, &err)
	if response == nil do return
	f.status = 200
	if send(NS.BOOL, response, "isKindOfClass:", objc_class_object("NSHTTPURLResponse")) do f.status = int(send(NS.Integer, response, "statusCode"))
	if data == nil do return
	n := int(send(NS.UInteger, data, "length"))
	f.data = make([]u8, n, nv_heap())
	send(nil, data, "getBytes:length:", raw_data(f.data), NS.UInteger(n))
}

// NSWorkspace's openURL: / UIApplication's openURL:options:completionHandler: (asynchronous: true
// once handed over).
@(private)
_open_url :: proc(url: string) -> bool {
	ns_url := send(^NS.URL, NS.URL, "URLWithString:", ns_string(url))
	if ns_url == nil do return false
	when IS_IOS {
		app := send(^NS.Object, objc_class_object("UIApplication"), "sharedApplication")
		send(nil, app, "openURL:options:completionHandler:", ns_url, NS.Dictionary.dictionary(), rawptr(nil))
		return true
	} else {
		ws := send(^NS.Object, objc_class_object("NSWorkspace"), "sharedWorkspace")
		return bool(send(NS.BOOL, ws, "openURL:", ns_url))
	}
}

// iOS: UIApplicationOpenSettingsURLString ("app-settings:"), the app's page in Settings. macOS has none.
@(private)
_open_settings :: proc(actions: []string) -> bool {
	when IS_IOS {
		if len(actions) == 0 do return _open_url("app-settings:")
	}
	return false
}

// The general pasteboard: UIPasteboard's string, or NSPasteboard's cleared then given the string.
@(private)
_clipboard_set :: proc(text: string) -> bool {
	when IS_IOS {
		board := send(^NS.Object, objc_class_object("UIPasteboard"), "generalPasteboard")
		send(nil, board, "setString:", ns_string(text))
		return true
	} else {
		board := send(^NS.Object, objc_class_object("NSPasteboard"), "generalPasteboard")
		send(NS.Integer, board, "clearContents")
		return bool(send(NS.BOOL, board, "setString:forType:", ns_string(text), ns_string("public.utf8-plain-text")))
	}
}

@(private)
_post_main :: proc(f: ^Fetch) {
	dispatch_async_f(&_dispatch_main_q, f, fetch_main)
}

@(private)
fetch_main :: proc "c" (data: rawptr) {
	f := (^Fetch)(data)
	context = f.ctx
	fetch_notify(f)
}

@(private)
cg_rect :: #force_inline proc "contextless" (x, y, w, h: f64) -> NS.Rect {
	return {{NS.Float(x), NS.Float(y)}, {NS.Float(w), NS.Float(h)}}
}

@(private)
cg_fill :: proc "contextless" (p: ^Painter, c: Color) -> CGContextRef {
	ctx := CGContextRef(p.native)
	CGContextSetRGBFillColor(ctx, NS.Float(c.r), NS.Float(c.g), NS.Float(c.b), NS.Float(c.a))
	return ctx
}

@(private)
cg_stroke :: proc "contextless" (p: ^Painter, c: Color, width: f64) -> CGContextRef {
	ctx := CGContextRef(p.native)
	CGContextSetRGBStrokeColor(ctx, NS.Float(c.r), NS.Float(c.g), NS.Float(c.b), NS.Float(c.a))
	CGContextSetLineWidth(ctx, NS.Float(width))
	return ctx
}

@(private)
_fill_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	CGContextFillRect(cg_fill(p, color), cg_rect(x, y, w, h))
}

@(private)
_stroke_rect :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	CGContextStrokeRectWithWidth(cg_stroke(p, color, width), cg_rect(x, y, w, h), NS.Float(width))
}

@(private)
_draw_line :: proc(p: ^Painter, x0, y0, x1, y1: f64, color: Color, width: f64) {
	ctx := cg_stroke(p, color, width)
	CGContextSetLineCap(ctx, CG_LINE_CAP_ROUND)
	CGContextBeginPath(ctx)
	CGContextMoveToPoint(ctx, NS.Float(x0), NS.Float(y0))
	CGContextAddLineToPoint(ctx, NS.Float(x1), NS.Float(y1))
	CGContextStrokePath(ctx)
}

// draw_lines in one stroke: {x0, y0, x1, y1} is two CGPoints, so the segments are the point pairs.
@(private)
_draw_lines_cg :: proc(p: ^Painter, segments: [][4]f64, color: Color, width: f64) {
	if len(segments) == 0 do return
	ctx := cg_stroke(p, color, width)
	CGContextSetLineCap(ctx, CG_LINE_CAP_ROUND)
	CGContextStrokeLineSegments(ctx, ([^][2]f64)(raw_data(segments)), uint(2 * len(segments)))
}

@(private)
_fill_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color) {
	CGContextFillEllipseInRect(cg_fill(p, color), cg_rect(x, y, w, h))
}

@(private)
_stroke_ellipse :: proc(p: ^Painter, x, y, w, h: f64, color: Color, width: f64) {
	CGContextStrokeEllipseInRect(cg_stroke(p, color, width), cg_rect(x, y, w, h))
}

// Angles grow clockwise on screen: in these top-left contexts CoreGraphics' counterclockwise
// (clockwise = 0) is clockwise. The cap is reset to butt, since _draw_line leaves it round.
@(private)
_stroke_arc :: proc(p: ^Painter, cx, cy, radius, start, sweep: f64, color: Color, width: f64) {
	ctx := cg_stroke(p, color, width)
	CGContextSetLineCap(ctx, CG_LINE_CAP_BUTT)
	CGContextBeginPath(ctx)
	a0 := start * math.PI / 180
	CGContextAddArc(ctx, NS.Float(cx), NS.Float(cy), NS.Float(radius), NS.Float(a0), NS.Float(a0 + sweep * math.PI / 180), 0)
	CGContextStrokePath(ctx)
}

// Per-canvas draw state (Canvas_State.extra, in the page's arena): the attribute dictionary of
// the last text style drawn, retained and reused while the style repeats (the font, the color
// and the dictionary itself are all objects a text draw would otherwise make), and a redraw asked
// for from inside on_draw (apple_canvas_flush_redraw).
@(private) Apple_Canvas :: struct {
	style:         Text_Style,
	attrs:         ^NS.Object, // nil until the first text draw
	drawing:       bool,       // inside drawRect:
	redraw_queued: bool,       // canvas_redraw was called while drawing
	pending:       ^Apple_Canvas_Redraw, // macOS: the main-queue hop in flight, nil when none
	metal:         ^Metal_Canvas,        // Canvas.metal's Metal_Canvas, nil without
	link:          ^NS.Object,           // the CADisplayLink (canvas_link_resume; macOS: for Canvas.frame_rate), nil until needed
	link_rate:     f64,                  // the Canvas.frame_rate it runs at
	touch:         ^NS.Object,           // iOS: the touch on_pointer follows (a pinch's second is the recognizer's)
	hidden_held:   bool,                 // iOS: a redraw held while the canvas is in a hidden subtree (canvas_wake_hidden)
	focus_wanted:  bool,                 // canvas_focus before the view was in a window: on the move into one
	sizes:         [MEASURE_SLOTS]Apple_Measure, // _measure_text's answers, by the text's hash
	lines:         [LINE_SLOTS]Apple_Line,       // _draw_text's laid-out lines, by the same hash
	heights:       [16]Apple_Height,             // apple_line_height's, by font
	n_heights, next_height: int,
}

@(private) Apple_Height :: struct {
	key: Apple_Text_Key,
	h:   f64,
}

// A drawn text's CTLine, kept across frames: laying the text out was most of a draw's cost.
@(private) LINE_SLOTS :: 256
@(private) Apple_Line :: struct {
	key:    Apple_Text_Key,
	line:   CTLineRef, // retained; nil = empty slot
	ascent: f64,
	width:  f64,
}

@(private) Apple_Text_Key :: struct {
	hash:    u64, // of the text and the style's font fields
	len:     int,
	size:    f64,
	font:    u64, // Font.id, 0 = none
	weight:  Weight,
	italic:  bool,
	spacing: f64, // letter_spacing
	line:    f64, // line_height: not the CTLine's, but the measure's
}

@(private)
apple_text_key :: proc(text: string, style: Text_Style) -> Apple_Text_Key {
	sz := [3]f64{style.size, style.letter_spacing, style.line_height}
	fid := style.font.id if style.font != nil else 0
	k := hash.fnv64a(transmute([]u8)text)
	k = hash.fnv64a(mem.ptr_to_bytes(&sz), k) ~ fid ~ (u64(style.weight) << 56) ~ (u64(style.italic) << 63)
	return {max(k, 1), len(text), style.size, fid, style.weight, style.italic, style.letter_spacing, style.line_height}
}

// sizeWithAttributes: lays the text out each call; a canvas re-measures the same labels every frame.
@(private) MEASURE_SLOTS :: 128
@(private) Apple_Measure :: struct {
	key:  Apple_Text_Key, // hash 0 = empty slot
	w, h: f64,
}

// A redraw asked for during drawRect:. CoreAnimation drops a setNeedsDisplay issued while the
// layer displays (the flag is cleared when the draw returns), so it is re-issued later: on iOS
// from the canvas's display link, on macOS from the next turn of the main queue. On the heap like
// Image_Fetch: the page can die before the hop lands, and apple_canvas_dispose detaches it.
@(private) Apple_Canvas_Redraw :: struct {
	h: ^Canvas_State, // nil once the canvas's scope died
}

@(private)
apple_canvas_init :: proc(h: ^Canvas_State) {
	c := scope_new_in(Apple_Canvas)
	h.extra = c
	scope_on_dispose(apple_canvas_dispose, c)
}

@(private)
apple_canvas_dispose :: proc(data: rawptr) {
	c := (^Apple_Canvas)(data)
	if c.attrs != nil do send(nil, c.attrs, "autorelease")
	if c.pending != nil do c.pending.h = nil // the hop lands on nothing
	for &l in c.lines do if l.line != nil do CFRelease(rawptr(l.line))
	if c.link != nil do send(nil, c.link, "invalidate") // leaves the run loop and lets go of the view
}

// drawRect: on both OSes. Its own callback bracket keeps `h` alive through the flush when on_draw
// popped the page (the outermost callback_exit destroys the retired scope).
@(private)
apple_canvas_draw :: proc(h: ^Canvas_State, ctx: rawptr, width, height: f64) {
	callback_enter()
	defer callback_exit()
	c := (^Apple_Canvas)(h.extra)
	c.drawing = true
	canvas_draw_notify(h, ctx, width, height)
	c.drawing = false
	canvas_metal_present(h)
	when !IS_IOS {
		if scope_live(h.scope) && tip_items_changed(h) do canvas_tooltips_install(h)
	}
	apple_canvas_flush_redraw(h)
}

// True inside drawRect:, where CoreAnimation would drop the setNeedsDisplay; the request is
// parked for apple_canvas_flush_redraw instead.
@(private)
apple_canvas_park_redraw :: proc(h: ^Canvas_State) -> bool {
	c := (^Apple_Canvas)(h.extra)
	if c.drawing do c.redraw_queued = true
	return c.drawing
}

// Re-issues a parked redraw: on iOS the display link's next frame takes it, on macOS the next
// turn of the main queue; one hop in flight is enough, since it invalidates the whole view.
@(private)
apple_canvas_flush_redraw :: proc(h: ^Canvas_State) {
	c := (^Apple_Canvas)(h.extra)
	if !c.redraw_queued do return
	when IS_IOS {
		canvas_link_resume(h)
	} else {
		if h.canvas.frame_rate > 0 && canvas_link_resume(h) do return
		c.redraw_queued = false
		if c.pending != nil do return
		t := new(Apple_Canvas_Redraw, nv_heap())
		t.h = h
		c.pending = t
		dispatch_async_f(&_dispatch_main_q, t, apple_canvas_redraw_main)
	}
}

CA_Frame_Rate_Range :: struct { minimum, maximum, preferred: f32 }

// A redraw asked for inside on_draw waits for a frame of a CADisplayLink (nvFrame:), which on iOS also
// asks a ProMotion display for 120 Hz (UIKit alone commits at 60). The run loop owns the link until
// apple_canvas_dispose invalidates it. False before macOS 14, whose views have none.
@(private)
canvas_link_resume :: proc "c" (h: ^Canvas_State) -> bool {
	c := (^Apple_Canvas)(h.extra)
	if c.link == nil {
		view, frame := (^NS.Object)(h.view), intrinsics.objc_find_selector("nvFrame:")
		when IS_IOS {
			c.link = send(^NS.Object, CA_Display_Link, "displayLinkWithTarget:selector:", view, frame)
		} else {
			if !send(NS.BOOL, view, "respondsToSelector:", intrinsics.objc_find_selector("displayLinkWithTarget:selector:")) do return false
			c.link = send(^NS.Object, view, "displayLinkWithTarget:selector:", view, frame)
		}
		send(nil, c.link, "addToRunLoop:forMode:", send(^NS.Object, NS.RunLoop, "mainRunLoop"), NS.RunLoopCommonModes)
		c.link_rate = -1
	}
	if c.link_rate != h.canvas.frame_rate {
		c.link_rate = h.canvas.frame_rate
		rate := f32(c.link_rate)
		send(nil, c.link, "setPreferredFrameRateRange:", rate > 0 ? CA_Frame_Rate_Range{rate, rate, rate} : {80, 120, 120})
	}
	send(nil, c.link, "setPaused:", NS.BOOL(false))
	return true
}

// The link's nvFrame:. Pauses on the first frame with nothing to redraw (also a canvas that is no longer
// displayed). UIKit still draws a canvas under a hidden view, so an animation there (a spinner) would run
// on unseen: its redraw is held until canvas_wake_hidden shows the subtree again.
@(private)
canvas_link_frame :: proc "c" (self: NS.id, _: NS.SEL, link: NS.id) {
	h := objc_handle(self, Canvas_State)
	c := (^Apple_Canvas)(h.extra)
	if c.redraw_queued {
		if !canvas_frame_due(h, send(f64, (^NS.Object)(link), "timestamp")) do return
		c.redraw_queued = false
		when IS_IOS do c.hidden_held = canvas_in_hidden((^NS.Object)(self))
		if !c.hidden_held {
			context = h.ctx
			_canvas_redraw(h)
			return
		}
	}
	send(nil, (^NS.Object)(link), "setPaused:", NS.BOOL(true))
}

@(private)
apple_canvas_redraw_main :: proc "c" (data: rawptr) {
	t := (^Apple_Canvas_Redraw)(data)
	h := t.h
	context = h != nil ? h.ctx : runtime.default_context()
	free(t, nv_heap())
	if h == nil do return // the page was popped meanwhile
	(^Apple_Canvas)(h.extra).pending = nil
	_canvas_redraw(h) // not drawing now, so setNeedsDisplay sticks
}

// A cached CTLine drawn at (x, y) as the line box's top left, as drawAtPoint:withAttributes: would.
@(private)
_draw_text :: proc(p: ^Painter, text: string, x, y: f64, style: Text_Style) {
	if strings.contains_rune(text, '\n') { // a CTLine is one line
		send(nil, ns_string(text), "drawAtPoint:withAttributes:", NS.Point{NS.Float(x), NS.Float(y)}, apple_text_attrs(p, style))
		return
	}
	l := apple_line(p, text, style)
	if l == nil do return
	baseline := l.ascent
	if style.line_height > 0 do baseline, _ = text_line_box(l.ascent, apple_line_height(p, style) - l.ascent, style)
	ctx := CGContextRef(p.native)
	col := style.color
	CGContextSetRGBFillColor(ctx, NS.Float(col.r), NS.Float(col.g), NS.Float(col.b), NS.Float(col.a))
	CGContextSetTextMatrix(ctx, {1, 0, 0, -1, 0, 0}) // the view is flipped; not gstate, so set per draw
	CGContextSetTextPosition(ctx, NS.Float(x), NS.Float(y + baseline))
	CTLineDraw(l.line, ctx)
}

// The attributes of a CTLine in the style's font, its colour from the context; kerned by the spacing.
@(private)
apple_line_attrs :: proc(style: Text_Style) -> ^NS.Dictionary {
	keys := [3]^NS.Object{NS.AT("NSFont"), NS.AT("CTForegroundColorFromContext"), NS.AT("NSKern")}
	values := [3]^NS.Object{apple_font(style, style.size, false), send(^NS.Object, objc_class_object("NSNumber"), "numberWithBool:", NS.BOOL(true)), nil}
	n: NS.UInteger = 2
	if style.letter_spacing != 0 {
		values[2] = send(^NS.Object, objc_class_object("NSNumber"), "numberWithDouble:", style.letter_spacing)
		n = 3
	}
	return NS.Dictionary.dictionaryWithObjects((^NS.id)(&values[0]), (^^NS.Copying)(&keys[0]), n)
}

// The canvas's cached line for `text` in `style`'s font; its colour comes from the context.
@(private)
apple_line :: proc(p: ^Painter, text: string, style: Text_Style) -> ^Apple_Line {
	c := (^Apple_Canvas)(p.h.extra)
	k := apple_text_key(text, style)
	e := &c.lines[k.hash % LINE_SLOTS]
	if e.line != nil && e.key == k do return e
	attrs := apple_line_attrs(style)
	ns := ns_string(text)
	if ns == nil do return nil // not UTF-8: initWithString: would throw
	str := send(^NS.Object, objc_class_object("NSAttributedString"), "alloc")
	str = send(^NS.Object, str, "initWithString:attributes:", ns, attrs)
	line := CTLineCreateWithAttributedString(str)
	send(nil, str, "release")
	if line == nil do return nil
	if e.line != nil do CFRelease(rawptr(e.line))
	// The font's ascent, not the line's: a fallback (an emoji) would lower this run's baseline
	// below its neighbours'.
	w := CTLineGetTypographicBounds(line, nil, nil, nil)
	asc := send(NS.Float, apple_font(style, style.size, false), "ascender")
	e^ = {k, line, f64(asc), w}
	return e
}

// The same, in a turned CTM (gstate, like the clips).
@(private)
_draw_text_rotated :: proc(p: ^Painter, text: string, x, y, angle: f64, style: Text_Style) {
	ctx := CGContextRef(p.native)
	CGContextSaveGState(ctx)
	CGContextTranslateCTM(ctx, NS.Float(x), NS.Float(y))
	CGContextRotateCTM(ctx, NS.Float(angle))
	_draw_text(p, text, 0, 0, style)
	CGContextRestoreGState(ctx)
}

// sizeWithAttributes: is the box drawAtPoint:withAttributes: fills: the advance and the line height.
@(private)
_measure_text :: proc(p: ^Painter, text: string, style: Text_Style) -> (width, height: f64) {
	c := (^Apple_Canvas)(p.h.extra)
	tk := apple_text_key(text, style)
	k := tk.hash
	e := &c.sizes[k % MEASURE_SLOTS]
	if e.key == tk do return e.w, e.h
	// The width from the line _draw_text then reuses; the height is the font's line height, or
	// the line box's.
	w, h: f64
	l: ^Apple_Line
	if text != "" && !strings.contains_rune(text, '\n') do l = apple_line(p, text, style)
	if l != nil {
		w, h = l.width, apple_line_height(p, style)
		if style.line_height > 0 do h = style.line_height * style.size
	} else {
		size := send(NS.Size, ns_string(text), "sizeWithAttributes:", apple_text_attrs(p, style))
		w, h = f64(size.width), f64(size.height)
	}
	e^ = {tk, w, h}
	return e.w, e.h
}

// The same without a canvas or its caches: a CTLine's width (sizeWithAttributes: for several
// lines) and the font's line height.
@(private)
_text_size :: proc(text: string, style: Text_Style) -> (width, height: f64) {
	key := NS.AT("NSFont")
	font := apple_font(style, style.size, false)
	attrs := NS.Dictionary.dictionaryWithObjects((^NS.id)(&font), (^^NS.Copying)(&key), 1)
	height = f64(send(NS.Size, ns_string("A"), "sizeWithAttributes:", attrs).height)
	if style.line_height > 0 do height = style.line_height * style.size
	ns := ns_string(text)
	if text == "" || ns == nil do return 0, height
	if strings.contains_rune(text, '\n') {
		size := send(NS.Size, ns, "sizeWithAttributes:", apple_line_attrs(style))
		return f64(size.width), f64(size.height)
	}
	str := send(^NS.Object, objc_class_object("NSAttributedString"), "alloc")
	str = send(^NS.Object, str, "initWithString:attributes:", ns, apple_line_attrs(style))
	line := CTLineCreateWithAttributedString(str)
	send(nil, str, "release")
	if line == nil do return 0, height
	width = f64(CTLineGetTypographicBounds(line, nil, nil, nil))
	CFRelease(rawptr(line))
	return
}

// sizeWithAttributes:'s height for the style's font (the same for any one-line text), per canvas.
@(private)
apple_line_height :: proc(p: ^Painter, style: Text_Style) -> f64 {
	c := (^Apple_Canvas)(p.h.extra)
	k := apple_text_key("", style)
	for e in c.heights[:c.n_heights] do if e.key == k do return e.h
	h := f64(send(NS.Size, ns_string("A"), "sizeWithAttributes:", apple_text_attrs(p, style)).height)
	e := Apple_Height{k, h}
	if c.n_heights < len(c.heights) {
		c.heights[c.n_heights] = e
		c.n_heights += 1
	} else {
		c.heights[c.next_height] = e
		c.next_height = (c.next_height + 1) % len(c.heights)
	}
	return h
}

// The canvas's attribute dictionary for `style`, kept while the style repeats.
@(private)
apple_text_attrs :: proc(p: ^Painter, style: Text_Style) -> ^NS.Object {
	c := (^Apple_Canvas)(p.h.extra)
	if c.attrs == nil || c.style != style {
		keys := [3]^NS.Object{NS.AT("NSFont"), NS.AT("NSColor"), NS.AT("NSKern")}
		values := [3]^NS.Object{apple_font(style, style.size, false), canvas_color(style.color), nil}
		n: NS.UInteger = 2
		if style.letter_spacing != 0 {
			values[2] = send(^NS.Object, objc_class_object("NSNumber"), "numberWithDouble:", style.letter_spacing)
			n = 3
		}
		attrs := (^NS.Object)(NS.Dictionary.dictionaryWithObjects((^NS.id)(&values[0]), (^^NS.Copying)(&keys[0]), n))
		send(nil, attrs, "retain")
		if c.attrs != nil do send(nil, c.attrs, "release")
		c.attrs, c.style = attrs, style
	}
	return c.attrs
}

// A label's text, its spans first, each run in its style's font (`size` and the heading's weight
// for zero fields, as the label's), colour and letter spacing, all in the label's alignment
// (NSTextField's alignment, UILabel's textAlignment), line breaks and line height; nil (the plain
// text will do) without spans, letter spacing or a line height. Lines are `line_height × pointSize`
// of the label's font apart: the paragraph's line height fixed, where AppKit and UIKit put the
// glyphs at the line's bottom, so the baseline is raised to keep the ascent's share of the line
// (text_line_box). Autoreleased.
@(private)
apple_label_text :: proc(label: ^NS.Object, h: ^Label_State, size: f64) -> ^NS.Object {
	s := h.label.style
	if len(h.label.spans) == 0 && s.letter_spacing == 0 && s.line_height <= 0 do return nil
	font := apple_font(s, size, h.label.heading)
	number :: proc "contextless" (v: f64) -> ^NS.Object { return send(^NS.Object, objc_class_object("NSNumber"), "numberWithDouble:", v) }
	para := send(^NS.Object, send(^NS.Object, objc_class_object("NSMutableParagraphStyle"), "alloc"), "init")
	send(nil, para, "autorelease")
	when IS_IOS do send(nil, para, "setAlignment:", send(NS.Integer, label, "textAlignment"))
	else do send(nil, para, "setAlignment:", send(NS.Integer, label, "alignment"))
	send(nil, para, "setLineBreakMode:", send(NS.Integer, label, "lineBreakMode"))
	baseline: ^NS.Object
	if s.line_height > 0 {
		ascent := f64(send(NS.Float, font, "ascender"))
		descent := -f64(send(NS.Float, font, "descender"))
		line := s.line_height * font_point_size(font)
		send(nil, para, "setMinimumLineHeight:", NS.Float(line))
		send(nil, para, "setMaximumLineHeight:", NS.Float(line))
		if natural := ascent + descent; natural > 0 do baseline = number(descent * (line - natural) / natural) // from L - descent to ascent × L / natural
	}
	str := send(^NS.Object, send(^NS.Object, objc_class_object("NSMutableAttributedString"), "alloc"), "init")
	send(nil, str, "autorelease")
	// A run; NSKern (0 too) whenever the label is spaced, as a label without spans always was.
	add :: proc(str, para, baseline: ^NS.Object, text: string, font: ^NS.Object, s: Text_Style, spaced: bool) -> bool {
		ns := ns_string(text)
		if ns == nil do return false
		keys := [5]^NS.Object{NS.AT("NSFont"), NS.AT("NSColor"), NS.AT("NSParagraphStyle"), NS.AT("NSKern"), NS.AT("NSBaselineOffset")}
		color := s.color.a > 0 ? canvas_color(s.color) : send(^NS.Object, Sys_Color, "labelColor")
		values := [5]^NS.Object{font, color, para, number(s.letter_spacing), baseline}
		n: NS.UInteger = 3
		if spaced do n = baseline != nil ? 5 : 4
		attrs := NS.Dictionary.dictionaryWithObjects((^NS.id)(&values[0]), (^^NS.Copying)(&keys[0]), n)
		run := send(^NS.Object, send(^NS.Object, objc_class_object("NSAttributedString"), "alloc"), "initWithString:attributes:", ns, attrs)
		send(nil, str, "appendAttributedString:", run)
		send(nil, run, "release")
		return true
	}
	spaced := s.letter_spacing != 0 || s.line_height > 0
	for sp in h.label.spans {
		if !add(str, para, baseline, sp.text, apple_font(sp.style, size, h.label.heading), sp.style, spaced || sp.style.letter_spacing != 0) do return nil
	}
	if !add(str, para, baseline, h.label.text, font, s, spaced) do return nil
	return str
}

// Sys_Font / Sys_Color (NSFont / UIFont, NSColor / UIColor, which share the selectors used here)
// are aliased in appkit_macos.odin and uikit.odin.

// True when the style changes the font, so a widget keeps its native one otherwise.
@(private)
style_sets_font :: proc "contextless" (s: Text_Style) -> bool {
	return s.font != nil || s.size > 0 || s.weight != .Default || s.italic
}

// The font for `s` (autoreleased): the loaded face at the size (one face: its own weight and
// slant), else the system font; `size` and `bold` are the widget's defaults for the zero fields.
// Italic goes through the font descriptor's symbolic traits (Italic is 1 << 0 in both
// NSFontDescriptorSymbolicTraits and UIFontDescriptorSymbolicTraits).
@(private)
apple_font :: proc "contextless" (s: Text_Style, size: f64, bold: bool) -> ^NS.Object {
	sz := NS.Float(s.size > 0 ? s.size : size)
	if s.font != nil do return ct_font(s.font, f64(sz))
	weight: NS.Float // NSFontWeight / UIFontWeight values
	#partial switch text_weight(s.weight, bold) {
	case .Medium:   weight = 0.23
	case .Semibold: weight = 0.3
	case .Bold:     weight = 0.4
	}
	f := send(^NS.Object, Sys_Font, "systemFontOfSize:weight:", sz, weight)
	if s.italic {
		d := send(^NS.Object, f, "fontDescriptor")
		traits := send(u32, d, "symbolicTraits")
		d = send(^NS.Object, d, "fontDescriptorWithSymbolicTraits:", traits | 1)
		if italic := send(^NS.Object, Sys_Font, "fontWithDescriptor:size:", d, sz); italic != nil do f = italic
	}
	return f
}

@(private)
font_point_size :: proc "contextless" (f: ^NS.Object) -> f64 {
	return f64(send(NS.Float, f, "pointSize"))
}

// The sRGB components of an NSColor / UIColor (a dynamic color resolved for the current appearance).
@(private)
apple_color_components :: proc "contextless" (c: ^NS.Object) -> Color {
	c := c
	when !IS_IOS {
		space := send(^NS.Object, Color_Space, "sRGBColorSpace")
		c = send(^NS.Object, c, "colorUsingColorSpace:", space)
		if c == nil do return {}
	}
	r, g, b, a: NS.Float
	send(NS.BOOL, c, "getRed:green:blue:alpha:", &r, &g, &b, &a)
	return {f32(r), f32(g), f32(b), f32(a)}
}

// Height of a line of a label in `f`, in points (rounded up, plus a little room for the field).
@(private)
font_line_height :: proc "contextless" (f: ^NS.Object) -> NS.Float {
	asc, desc := send(NS.Float, f, "ascender"), send(NS.Float, f, "descender")
	return NS.Float(int(asc - desc + 0.999)) + 2
}

// One path: butt ends, round joins; the join goes back to miter (the default) for stroke_rect.
@(private)
_stroke_polyline :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	cg_stroke_path(p, points, color, width, CG_LINE_JOIN_ROUND)
}

// stroke_trace's: bevel joins, which CoreAnimation strokes far cheaper than round ones on dense data.
@(private)
_stroke_trace_cg :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64) {
	cg_stroke_path(p, points, color, width, CG_LINE_JOIN_BEVEL)
}

@(private)
cg_stroke_path :: proc(p: ^Painter, points: [][2]f64, color: Color, width: f64, join: i32) {
	ctx := cg_stroke(p, color, width)
	CGContextSetLineCap(ctx, CG_LINE_CAP_BUTT)
	CGContextSetLineJoin(ctx, join)
	CGContextBeginPath(ctx)
	CGContextAddLines(ctx, raw_data(points), uint(len(points)))
	CGContextStrokePath(ctx)
	CGContextSetLineJoin(ctx, CG_LINE_JOIN_MITER)
}

@(private)
_fill_polygon :: proc(p: ^Painter, points: [][2]f64, color: Color) {
	ctx := cg_fill(p, color)
	CGContextBeginPath(ctx)
	CGContextAddLines(ctx, raw_data(points), uint(len(points)))
	CGContextClosePath(ctx)
	CGContextFillPath(ctx)
}

// The clip is gstate: saved and restored around it. Every primitive sets its own colour, width
// and cap, and the text attributes are not gstate, so a restore leaves nothing stale.
@(private)
_clip_push :: proc(p: ^Painter, x, y, w, h: f64) {
	ctx := CGContextRef(p.native)
	CGContextSaveGState(ctx)
	CGContextClipToRect(ctx, cg_rect(x, y, w, h))
}

@(private)
_clip_pop :: proc(p: ^Painter) {
	CGContextRestoreGState(CGContextRef(p.native))
}

// A turned (and scaled) CTM in the gstate, like the clips.
@(private)
_transform_push :: proc(p: ^Painter, cx, cy, angle: f64, sx: f64 = 1, sy: f64 = 1) {
	ctx := CGContextRef(p.native)
	CGContextSaveGState(ctx)
	CGContextTranslateCTM(ctx, NS.Float(cx), NS.Float(cy))
	if sx != 1 || sy != 1 do CGContextScaleCTM(ctx, NS.Float(sx), NS.Float(sy))
	CGContextRotateCTM(ctx, NS.Float(angle))
	CGContextTranslateCTM(ctx, NS.Float(-cx), NS.Float(-cy))
}

@(private)
_transform_pop :: proc(p: ^Painter) {
	CGContextRestoreGState(CGContextRef(p.native))
}

// A transparency layer composited at the gstate's alpha (a layer starts at alpha 1, so nested
// ones multiply).
@(private)
_alpha_push :: proc(p: ^Painter, alpha: f32) {
	ctx := CGContextRef(p.native)
	CGContextSaveGState(ctx)
	CGContextSetAlpha(ctx, NS.Float(alpha))
	CGContextBeginTransparencyLayer(ctx, nil)
}

@(private)
_alpha_pop :: proc(p: ^Painter, _: f32) {
	ctx := CGContextRef(p.native)
	CGContextEndTransparencyLayer(ctx)
	CGContextRestoreGState(ctx)
}

// An RGBA bitmap context over `out`, flipped to a top-left origin as the canvases' are, with a
// stand-in canvas for the text caches and, for the multi-line text drawn through the string
// drawing API, the context made current (apple_offscreen_enter).
@(private)
_render_offscreen :: proc(width, height: int, draw: proc(user: rawptr, p: ^Painter), user: rawptr, out: []u8) -> bool {
	NS.scoped_autoreleasepool() // the draw's strings and attributes, as drawRect:'s
	space := CGColorSpaceCreateDeviceRGB()
	defer CGColorSpaceRelease(space)
	ctx := CGBitmapContextCreate(raw_data(out), uint(width), uint(height), 8, uint(width * 4), space, CG_IMAGE_ALPHA_PREMULTIPLIED_LAST)
	if ctx == nil do return false
	defer CGContextRelease(ctx)
	CGContextTranslateCTM(ctx, 0, NS.Float(height))
	CGContextScaleCTM(ctx, 1, -1)
	c := new(Apple_Canvas, nv_heap())
	defer {
		apple_canvas_dispose(c)
		free(c, nv_heap())
	}
	h := Canvas_State{extra = c, ctx = context}
	p := Painter{h = &h, native = rawptr(ctx)}
	saved := apple_offscreen_enter(ctx)
	offscreen_draw(&p, draw, user)
	apple_offscreen_leave(saved)
	CGContextFlush(ctx)
	offscreen_unpremultiply(out)
	return true
}
