package nvfmt

// core:fmt's printing in a small part of its code, for the web (fmt_web.odin): core:fmt prints
// any type through its type info, which costs a js build about 50 KB brotli. Natively nv keeps
// core:fmt itself (fmt_native.odin).
//
// Verbs: %v, %s, %d, %f and %q, with a width (`0` pads numbers with zeros, `-` pads on the right)
// and a precision. %v prints numbers, booleans, strings, enums by name, pointers, and structs,
// arrays and slices of those as core:fmt does; floats in their shortest form, %f with 3 decimals
// by default. Unlike core:fmt, a verb that does not fit its argument prints the value anyway,
// extra arguments are dropped, other types print as `<?>`, and %q escapes only control
// characters, `"` and `\`. `{{` and `}}` print one brace, as in core:fmt; its `{}` verbs are not
// supported (a lone `{` prints as written).

import "base:runtime"
import "core:strconv"
import "core:strings"
import "core:unicode/utf8"

lite_sbprintf :: proc(b: ^strings.Builder, format: string, args: ..any) -> string {
	n, i := 0, 0
	for i < len(format) {
		c := format[i]
		i += 1
		if (c == '{' || c == '}') && i < len(format) && format[i] == c {
			strings.write_byte(b, c)
			i += 1
			continue
		}
		if c != '%' || i >= len(format) {
			strings.write_byte(b, c)
			continue
		}
		if format[i] == '%' {
			strings.write_byte(b, '%')
			i += 1
			continue
		}
		spec := Spec{prec = -1}
		for ; i < len(format) && (format[i] == '-' || format[i] == '0'); i += 1 {
			if format[i] == '-' do spec.left = true
			else do spec.zero = true
		}
		for ; i < len(format) && is_digit(format[i]); i += 1 do spec.width = spec.width * 10 + int(format[i] - '0')
		if i < len(format) && format[i] == '.' {
			spec.prec = 0
			for i += 1; i < len(format) && is_digit(format[i]); i += 1 do spec.prec = spec.prec * 10 + int(format[i] - '0')
		}
		if i >= len(format) do break
		spec.verb = format[i]
		i += 1
		if n >= len(args) {
			strings.write_string(b, "%!(MISSING ARGUMENT)")
			continue
		}
		write_padded(b, args[n], spec)
		n += 1
	}
	return strings.to_string(b^)
}

lite_tprintf :: proc(format: string, args: ..any) -> string {
	b := strings.builder_make(context.temp_allocator)
	return lite_sbprintf(&b, format, ..args)
}

lite_aprintf :: proc(format: string, args: ..any, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	return lite_sbprintf(&b, format, ..args)
}

// Into `buf`, cut at its end.
lite_bprintf :: proc(buf: []u8, format: string, args: ..any) -> string {
	b := strings.builder_from_bytes(buf)
	return lite_sbprintf(&b, format, ..args)
}

// Each argument as %v, `sep` between them.
lite_sbprint :: proc(b: ^strings.Builder, args: ..any, sep := " ") -> string {
	for a, i in args {
		if i > 0 do strings.write_string(b, sep)
		write_value(b, a, 'v', -1)
	}
	return strings.to_string(b^)
}

lite_tprint :: proc(args: ..any, sep := " ") -> string {
	b := strings.builder_make(context.temp_allocator)
	return lite_sbprint(&b, ..args, sep = sep)
}

lite_aprint :: proc(args: ..any, sep := " ", allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	return lite_sbprint(&b, ..args, sep = sep)
}

@(private)
Spec :: struct {
	verb:        u8,
	width:       int,
	prec:        int, // -1: none
	zero, left:  bool,
}

@(private)
is_digit :: proc(c: u8) -> bool { return c >= '0' && c <= '9' }

@(private)
write_padded :: proc(b: ^strings.Builder, arg: any, spec: Spec) {
	if spec.width == 0 {
		write_value(b, arg, spec.verb, spec.prec)
		return
	}
	tmp := strings.builder_make(context.temp_allocator)
	write_value(&tmp, arg, spec.verb, spec.prec)
	s := strings.to_string(tmp)
	pad := spec.width - utf8.rune_count(s)
	switch {
	case pad <= 0:
		strings.write_string(b, s)
	case spec.left:
		strings.write_string(b, s)
		for _ in 0 ..< pad do strings.write_byte(b, ' ')
	case spec.zero && is_number(arg):
		if len(s) > 0 && (s[0] == '-' || s[0] == '+') {
			strings.write_byte(b, s[0])
			s = s[1:]
		}
		for _ in 0 ..< pad do strings.write_byte(b, '0')
		strings.write_string(b, s)
	case:
		for _ in 0 ..< pad do strings.write_byte(b, ' ')
		strings.write_string(b, s)
	}
}

@(private)
is_number :: proc(arg: any) -> bool {
	#partial switch _ in runtime.type_info_base(type_info_of(arg.id)).variant {
	case ^runtime.Type_Info_Integer, ^runtime.Type_Info_Float: return true
	}
	return false
}

// `prec` is the precision, -1 for none. In a struct or array (`nested`), strings and enum names are
// quoted, as core:fmt does.
@(private)
write_value :: proc(b: ^strings.Builder, arg: any, verb: u8, prec: int, nested := false) {
	if arg.data == nil {
		strings.write_string(b, "<nil>")
		return
	}
	ti := runtime.type_info_base(type_info_of(arg.id))
	#partial switch info in ti.variant {
	case ^runtime.Type_Info_String:
		s: string
		if info.is_cstring do s = string((^cstring)(arg.data)^)
		else do s = (^string)(arg.data)^
		if verb == 'q' || nested do write_quoted(b, s)
		else do strings.write_string(b, s)
	case ^runtime.Type_Info_Boolean:
		strings.write_string(b, read_int(arg.data, ti.size) != 0 ? "true" : "false")
	case ^runtime.Type_Info_Integer:
		if info.signed do strings.write_i64(b, read_int(arg.data, ti.size))
		else do strings.write_u64(b, u64(read_int(arg.data, ti.size)) & mask(ti.size))
	case ^runtime.Type_Info_Rune:
		strings.write_rune(b, (^rune)(arg.data)^)
	case ^runtime.Type_Info_Float:
		v, bits := f64(0), 64
		switch ti.size {
		case 4: v, bits = f64((^f32)(arg.data)^), 32
		case 8: v = (^f64)(arg.data)^
		}
		p := prec
		if verb == 'f' && p < 0 do p = 3
		strings.write_float(b, v, p < 0 ? 'g' : 'f', p, bits)
	case ^runtime.Type_Info_Enum:
		v := read_int(arg.data, ti.size)
		for x, i in info.values {
			if i64(x) != v do continue
			if nested do write_quoted(b, info.names[i])
			else do strings.write_string(b, info.names[i])
			return
		}
		strings.write_string(b, "%!(BAD ENUM VALUE=")
		strings.write_i64(b, v)
		strings.write_byte(b, ')')
	case ^runtime.Type_Info_Pointer, ^runtime.Type_Info_Multi_Pointer:
		buf: [16]u8
		strings.write_string(b, "0x")
		strings.write_string(b, strconv.write_bits(buf[:], u64((^uintptr)(arg.data)^), 16, false, 64, "0123456789ABCDEF", {}))
	case ^runtime.Type_Info_Struct:
		if named, ok := type_info_of(arg.id).variant.(^runtime.Type_Info_Named); ok do strings.write_string(b, named.name)
		strings.write_byte(b, '{')
		for i in 0 ..< int(info.field_count) {
			if i > 0 do strings.write_string(b, ", ")
			strings.write_string(b, info.names[i])
			strings.write_string(b, " = ")
			field := any{rawptr(uintptr(arg.data) + info.offsets[i]), info.types[i].id}
			write_value(b, field, 'v', -1, true)
		}
		strings.write_byte(b, '}')
	case ^runtime.Type_Info_Array:
		write_elems(b, arg.data, info.elem, info.count)
	case ^runtime.Type_Info_Slice:
		s := (^runtime.Raw_Slice)(arg.data)
		write_elems(b, s.data, info.elem, s.len)
	case ^runtime.Type_Info_Dynamic_Array:
		a := (^runtime.Raw_Dynamic_Array)(arg.data)
		write_elems(b, a.data, info.elem, a.len)
	case:
		strings.write_string(b, "<?>")
	}
}

@(private)
write_elems :: proc(b: ^strings.Builder, data: rawptr, elem: ^runtime.Type_Info, count: int) {
	strings.write_byte(b, '[')
	for i in 0 ..< count {
		if i > 0 do strings.write_string(b, ", ")
		write_value(b, any{rawptr(uintptr(data) + uintptr(i * elem.size)), elem.id}, 'v', -1, true)
	}
	strings.write_byte(b, ']')
}

@(private)
read_int :: proc(p: rawptr, size: int) -> i64 {
	switch size {
	case 1: return i64((^i8)(p)^)
	case 2: return i64((^i16)(p)^)
	case 4: return i64((^i32)(p)^)
	}
	return (^i64)(p)^
}

@(private)
mask :: proc(size: int) -> u64 {
	return size >= 8 ? max(u64) : 1 << uint(size * 8) - 1
}

@(private)
write_quoted :: proc(b: ^strings.Builder, s: string) {
	hex := "0123456789abcdef"
	strings.write_byte(b, '"')
	for r in s {
		switch r {
		case '"':  strings.write_string(b, `\"`)
		case '\\': strings.write_string(b, `\\`)
		case '\n': strings.write_string(b, `\n`)
		case '\r': strings.write_string(b, `\r`)
		case '\t': strings.write_string(b, `\t`)
		case 0 ..< 0x20, 0x7f:
			strings.write_string(b, `\x`)
			strings.write_byte(b, hex[r >> 4])
			strings.write_byte(b, hex[r & 15])
		case: strings.write_rune(b, r)
		}
	}
	strings.write_byte(b, '"')
}
