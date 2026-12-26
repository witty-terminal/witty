module osc

import x11rgb
import zig_fmt
import lib_allocator

// --- Original Ghostty Comments Start: src/terminal/osc/parsers/color.zig
//
// Source: /Users/alexander/code/3rd/ghostty/src/terminal/osc/parsers/color.zig
//
// The possible operations we support for colors.
// Parse OSCs 4, 5, 10-19, 104, 110-119
// If we've collected any extra data parse that, otherwise use an empty
// string.
// Check and make sure that we're parsing the correct OSCs
// Parse any color operation string. This should NOT include the operation
// itself, but only the body of the operation. e.g. for "4;a;b;c" the body
// should be "a;b;c" and the operation should be set accordingly.
//
// Color parsing is fairly complicated so we pull this out to a specialized
// function rather than go through our OSC parsing state machine. This is
// much slower and requires more memory (since we need to buffer the full
// request) but grants us an easier to understand and testable implementation.
//
// If color changing ends up being a bottleneck we can optimize this later.
// OSC 4/5
// Note: in ANY error scenario below we return the accumulated results.
// This matches the xterm behavior (see misc.c ChangeAnsiColorRequest)
// We expect a `c; spec` pair. If either doesn't exist then
// we return the results up to this point.
// Color must be numeric. u9 because that'll fit our palette + special
// Parse the color.
// OSC5 maps directly to the Special enum.
// OSC4 maps 0-255 to palette, 256-259 to special offset
// by the palette count.
// "?" always results in a query.
// OSC 104/105: Reset ANSI Colors
// Note: xterm stops parsing the reset list on any error, but we're
// more flexible and try the next value. This matches the behavior of
// Kitty and I don't see a downside to being more flexible here. Hopefully
// no one depends on the exact behavior of xterm.
// If no parameters are given, we reset the full table.
// Empty color strings are ignored, not treated as an error.
// Color must be numeric. u9 because that'll fit our palette + special
// Parse the color.
// OSC105 maps directly to the Special enum.
// OSC104 maps 0-255 to palette, 256-259 to special offset
// by the palette count.
// OSC 10-19: Get/Set Dynamic Colors
// Note: in ANY error scenario below we return the accumulated results.
// This matches the xterm behavior (see misc.c ChangeColorsRequest)
// Each successive value uses the next color so long as it exists.
// OSC 110-119: Reset Dynamic Colors
// A segmented list is used to avoid copying when many operations
// are given in a single OSC. In most cases, OSC 4/104/etc. send
// very few so the prealloc is optimized for that.
//
// The exact prealloc value is chosen arbitrarily assuming most
// color ops have very few. If we can get empirical data on more
// typical values we can switch to that.
// A single operation related to the terminal color palette.
// Test every palette index
// Simple color set
// printf '\e]4;0;red\\'
// Simple color query
// printf '\e]4;0;?\\'
// Trailing invalid data produces results up to that point
// printf '\e]4;0;red;\e\\'
// Whitespace doesn't produce a working value in xterm but we
// allow it because Kitty does and it seems harmless.
//
// printf '\e]4;0;red \e\\'
// Test every special color
// Simple color set
// printf '\e]4;256;red\\'
// Test every special color
// Simple color set
// printf '\e]4;256;red\\'
// printf '\e]4;0;red;1;blue\e\\'
// Multiple requests with same index overwrite each other
// printf '\e]4;0;red;0;blue\e\\'
// Test every palette index
// Simple color set
// printf '\e]104;0\\'
// Test every special color
// Simple color set
// printf '\e]104;256\\'
// OSC 10-19: Get/Set Dynamic Colors
// Example script:
// printf '\e]10;red\e\\'
// Example script:
// printf '\e]11;red;blue\e\\'
// OSC 110-119: Reset Dynamic Colors
// Example script:
// printf '\e]110\e\\'
// xterm allows a trailing semicolon. script to verify:
//
// printf '\e]110;\e\\'
// xterm does NOT allow any whitespace
//
// printf '\e]110 \e\\'
//
// --- Original Ghostty Comments End: src/terminal/osc/parsers/color.zig

// OSC color operations to set, reset, or report color settings.
//
// Currently, these OSCs are handled by color operations:
// 4, 5, 10-19, 104, 105, 110-119

// The possible operations we support for colors.
pub enum ColorOperation as u8 {
	osc_4
	osc_5
	osc_10
	osc_11
	osc_12
	osc_13
	osc_14
	osc_15
	osc_16
	osc_17
	osc_18
	osc_19
	osc_104
	osc_105
	osc_110
	osc_111
	osc_112
	osc_113
	osc_114
	osc_115
	osc_116
	osc_117
	osc_118
	osc_119
}

// DynamicColor represents the dynamic color targets for OSC 10-19.
pub enum DynamicColor as u8 {
	foreground           = 10
	background           = 11
	cursor               = 12
	pointer_foreground   = 13
	pointer_background   = 14
	tektronix_foreground = 15
	tektronix_background = 16
	highlight_background = 17
	tektronix_cursor     = 18
	highlight_foreground = 19
}

// next returns the next DynamicColor in sequence, or none if at end.
pub fn (c DynamicColor) next() ?DynamicColor {
	if c == .highlight_foreground {
		return none
	}
	return unsafe { DynamicColor(u8(c) + 1) }
}

// SpecialColor represents special colors beyond the 256-color palette.
// This mirrors ghostty's `terminal.color.Special` enum(u3).
pub enum SpecialColor as u8 {
	bold // 0
	underline // 1
	blink // 2
	reverse // 3
	italic // 4
}

// RGB represents an RGB color.
pub struct RGB {
pub:
	r u8
	g u8
	b u8
}

// parse_rgb parses an X11 color specification string into an RGB value.
// Supported formats:
//   - rgb:RR/GG/BB (hex, 1-4 digits per channel)
//   - rgbi:R.R/G.G/B.B (float intensity 0.0-1.0)
//   - #RGB, #RRGGBB, #RRRGGGBBB, #RRRRGGGGBBBB
//   - Named X11 colors
pub fn parse_rgb(spec string) ?RGB {
	if spec.len == 0 {
		return none
	}

	// Hash colors are parsed before the named-color whitespace exception.
	if spec[0] == `#` {
		return parse_rgb_hash(spec[1..])
	}

	// Ghostty permits only literal spaces around X11 names. Other color forms
	// are parsed from the original, untrimmed spelling.
	if named := parse_named_color(spec.trim(' ')) {
		return named
	}

	if spec.starts_with('rgb:') {
		return parse_rgb_colon(spec[4..])
	}

	if spec.starts_with('rgbi:') {
		return parse_rgbi(spec[5..])
	}

	return none
}

// parse_rgb_colon parses "RR/GG/BB" format (1-4 hex digits per channel).
fn parse_rgb_colon(s string) ?RGB {
	s1 := s.index_u8(`/`)
	if s1 < 0 {
		return none
	}
	rest := s[s1 + 1..]
	s2 := rest.index_u8(`/`)
	if s2 < 0 {
		return none
	}
	part2 := rest[s2 + 1..]
	if part2.index_u8(`/`) >= 0 {
		return none
	}
	r := parse_color_channel(s[..s1]) or { return none }
	g := parse_color_channel(rest[..s2]) or { return none }
	b := parse_color_channel(part2) or { return none }
	return RGB{
		r: r
		g: g
		b: b
	}
}

// parse_color_channel parses a hex color channel value (1-4 digits).
// Scales the value to 8-bit range.
fn parse_color_channel(s string) ?u8 {
	if s.len == 0 || s.len > 4 {
		return none
	}
	val := u32(parse_hex(s) or { return none })
	// Scale to 8-bit using ghostty's formula: color * maxInt(u8) / divisor
	// where the divisor is the max value representable in the given number of
	// hex digits (4, 8, 12, or 16 bits).
	return match s.len {
		1 { u8(val * 255 / 15) } // maxInt(u4) = 15
		2 { u8(val * 255 / 255) } // maxInt(u8) = 255
		3 { u8(val * 255 / 4095) } // maxInt(u12) = 4095
		4 { u8(val * 255 / 65535) } // maxInt(u16) = 65535
		else { none }
	}
}

// parse_hex parses a hex string to an integer.
fn parse_hex(s string) ?u64 {
	return zig_fmt.parse_unsigned(s, 65535, 16) or { return none }
}

// parse_rgbi parses "R.R/G.G/B.B" format (floating point intensity).
fn parse_rgbi(s string) ?RGB {
	s1 := s.index_u8(`/`)
	if s1 < 0 {
		return none
	}
	rest := s[s1 + 1..]
	s2 := rest.index_u8(`/`)
	if s2 < 0 {
		return none
	}
	part2 := rest[s2 + 1..]
	if part2.index_u8(`/`) >= 0 {
		return none
	}
	r := parse_float_channel(s[..s1]) or { return none }
	g := parse_float_channel(rest[..s2]) or { return none }
	b := parse_float_channel(part2) or { return none }
	return RGB{
		r: r
		g: g
		b: b
	}
}

// parse_float_channel parses a floating point color channel (0.0-1.0).
fn parse_float_channel(s string) ?u8 {
	val := zig_fmt.parse_f64(s) or { return none }
	if val < 0.0 || val > 1.0 {
		return none
	}
	// ghostty fromIntensity truncates (@intFromFloat), it does not round.
	return u8(val * 255.0)
}

// parse_rgb_hash parses "#RGB", "#RRGGBB", "#RRRGGGBBB", "#RRRRGGGGBBBB".
fn parse_rgb_hash(s string) ?RGB {
	// Each channel is s.len/3 hex digits. parse_color_channel applies the same
	// ghostty scaling (color * 255 / max) as fromHex.
	w := match s.len {
		3 { 1 }
		6 { 2 }
		9 { 3 }
		12 { 4 }
		else {
			return none
		}
	}
	r := parse_color_channel(s[0..w]) or { return none }
	g := parse_color_channel(s[w..2 * w]) or { return none }
	b := parse_color_channel(s[2 * w..3 * w]) or { return none }
	return RGB{
		r: r
		g: g
		b: b
	}
}

// parse_named_color uses the complete, case-insensitive X.Org color table.
fn parse_named_color(name string) ?RGB {
	rgb := x11rgb.get(name) or { return none }
	return RGB{
		r: rgb.r
		g: rgb.g
		b: rgb.b
	}
}

// ColorTarget identifies what color is being operated on.
pub type ColorTarget = ColorTargetPalette | ColorTargetSpecial | ColorTargetDynamic

pub struct ColorTargetPalette {
pub:
	index u8
}

pub struct ColorTargetSpecial {
pub:
	color SpecialColor
}

pub struct ColorTargetDynamic {
pub:
	color DynamicColor
}

// ColorRequest represents a single color operation request.
pub type ColorRequest = ColorRequestSet
	| ColorRequestQuery
	| ColorRequestReset
	| ColorRequestResetPalette
	| ColorRequestResetSpecial

pub struct ColorRequestSet {
pub:
	target ColorTarget
	color  RGB
}

pub struct ColorRequestQuery {
pub:
	target ColorTarget
}

pub struct ColorRequestReset {
pub:
	target ColorTarget
}

pub struct ColorRequestResetPalette {}

pub struct ColorRequestResetSpecial {}

// ColoredTarget pairs a color target with an RGB color value.
pub struct ColoredTarget {
pub:
	target ColorTarget
	color  RGB
}

// parse_color_operation parses OSC color commands (4, 5, 10-19, 104, 110-119).
fn parse_color_operation(mut parser Parser, terminator_ch ?u8) ?Command {
	if !parser.has_allocator {
		parser.state = .invalid
		return none
	}
	data := parser.buffered()
	data_str := data.bytestr()

	// Determine the operation from the parser state
	op := match parser.state {
		.s_4 { ColorOperation.osc_4 }
		.s_5 { ColorOperation.osc_5 }
		.s_10 { ColorOperation.osc_10 }
		.s_11 { ColorOperation.osc_11 }
		.s_12 { ColorOperation.osc_12 }
		.s_13 { ColorOperation.osc_13 }
		.s_14 { ColorOperation.osc_14 }
		.s_15 { ColorOperation.osc_15 }
		.s_16 { ColorOperation.osc_16 }
		.s_17 { ColorOperation.osc_17 }
		.s_18 { ColorOperation.osc_18 }
		.s_19 { ColorOperation.osc_19 }
		.s_104 { ColorOperation.osc_104 }
		.s_110 { ColorOperation.osc_110 }
		.s_111 { ColorOperation.osc_111 }
		.s_112 { ColorOperation.osc_112 }
		.s_113 { ColorOperation.osc_113 }
		.s_114 { ColorOperation.osc_114 }
		.s_115 { ColorOperation.osc_115 }
		.s_116 { ColorOperation.osc_116 }
		.s_117 { ColorOperation.osc_117 }
		.s_118 { ColorOperation.osc_118 }
		.s_119 { ColorOperation.osc_119 }
		else {
			parser.state = .invalid
			return none
		}
	}

	// Parse the color data based on operation type. This mirrors Ghostty's
	// parseColor which produces a SegmentedList(Request). Here we produce a
	// []ColorRequest and store it directly on the command.
	requests := parse_color_data_alloc(parser.allocator, op, data_str) or {
		lib_allocator.SegmentedList[ColorRequest]{}
	}

	parser.command = ColorOperationCommand{
		op: op
		requests: requests
		terminator: Terminator.init(terminator_ch)
	}
	return parser.command
}

// parse_color_data parses the color data string based on operation type.
// Returns a list of parsed color requests.
fn parse_color_data_alloc(allocator lib_allocator.Allocator, op ColorOperation, data string) !lib_allocator.SegmentedList[ColorRequest] {
	return match op {
		.osc_4 { parse_get_set_ansi_color_alloc(allocator, .osc_4, data)! }
		.osc_5 { parse_get_set_ansi_color_alloc(allocator, .osc_5, data)! }
		.osc_104 { parse_reset_ansi_color_alloc(allocator, .osc_104, data)! }
		.osc_105 { parse_reset_ansi_color_alloc(allocator, .osc_105, data)! }
		.osc_10 { parse_get_set_dynamic_color_alloc(allocator, .foreground, data)! }
		.osc_11 { parse_get_set_dynamic_color_alloc(allocator, .background, data)! }
		.osc_12 { parse_get_set_dynamic_color_alloc(allocator, .cursor, data)! }
		.osc_13 { parse_get_set_dynamic_color_alloc(allocator, .pointer_foreground, data)! }
		.osc_14 { parse_get_set_dynamic_color_alloc(allocator, .pointer_background, data)! }
		.osc_15 { parse_get_set_dynamic_color_alloc(allocator, .tektronix_foreground, data)! }
		.osc_16 { parse_get_set_dynamic_color_alloc(allocator, .tektronix_background, data)! }
		.osc_17 { parse_get_set_dynamic_color_alloc(allocator, .highlight_background, data)! }
		.osc_18 { parse_get_set_dynamic_color_alloc(allocator, .tektronix_cursor, data)! }
		.osc_19 { parse_get_set_dynamic_color_alloc(allocator, .highlight_foreground, data)! }
		.osc_110 { parse_reset_dynamic_color_alloc(allocator, .foreground, data)! }
		.osc_111 { parse_reset_dynamic_color_alloc(allocator, .background, data)! }
		.osc_112 { parse_reset_dynamic_color_alloc(allocator, .cursor, data)! }
		.osc_113 { parse_reset_dynamic_color_alloc(allocator, .pointer_foreground, data)! }
		.osc_114 { parse_reset_dynamic_color_alloc(allocator, .pointer_background, data)! }
		.osc_115 { parse_reset_dynamic_color_alloc(allocator, .tektronix_foreground, data)! }
		.osc_116 { parse_reset_dynamic_color_alloc(allocator, .tektronix_background, data)! }
		.osc_117 { parse_reset_dynamic_color_alloc(allocator, .highlight_background, data)! }
		.osc_118 { parse_reset_dynamic_color_alloc(allocator, .tektronix_cursor, data)! }
		.osc_119 { parse_reset_dynamic_color_alloc(allocator, .highlight_foreground, data)! }
	}
}

// `std.mem.tokenizeScalar` skips empty fields.
fn color_tokens(data string) []string {
	mut result := []string{}
	for token in data.split(';') {
		if token.len > 0 {
			result << token
		}
	}
	return result
}

// OSC 4/5: Get/Set ANSI colors
fn parse_get_set_ansi_color_alloc(allocator lib_allocator.Allocator, op ColorOperation, data string) !lib_allocator.SegmentedList[ColorRequest] {
	// Note: in ANY error scenario below we return the accumulated results.
	// This matches the xterm behavior (see misc.c ChangeAnsiColorRequest)
	mut result := lib_allocator.SegmentedList[ColorRequest]{}
	tokens := color_tokens(data)
	mut offset := 0
	for offset < tokens.len {
		// We expect a `c;spec` pair. If either doesn't exist then
		// we return the results up to this point.
		color_str := tokens[offset]
		offset++
		if offset >= tokens.len {
			return result
		}
		spec_str := tokens[offset]
		offset++

		// Color must be numeric
		color_idx := u16(parse_int_unsigned_decimal(color_str, 511) or { return result })

		// Parse the target based on operation
		target := match op {
			.osc_5 {
				// OSC5 maps directly to the Special enum (0-4)
				if color_idx > 4 {
					return result
				}
				ColorTarget(ColorTargetSpecial{
					color: unsafe { SpecialColor(color_idx) }
				})
			}
			.osc_4 {
				// OSC4 maps 0-255 to palette, 256-260 to special
				if color_idx <= 255 {
					ColorTarget(ColorTargetPalette{
						index: u8(color_idx)
					})
				} else if color_idx >= 256 && color_idx <= 260 {
					ColorTarget(ColorTargetSpecial{
						color: unsafe { SpecialColor(color_idx - 256) }
					})
				} else {
					return result
				}
			}
			else {
				return result
			}
		}

		// "?" always results in a query.
		if spec_str == '?' {
			result.append(allocator, ColorRequest(ColorRequestQuery{ target: target })) or {
				result.deinit(allocator)
				return err
			}
			continue
		}

		rgb := parse_rgb(spec_str) or { return result }
		result.append(allocator, ColorRequest(ColorRequestSet{
			target: target
			color: rgb
		})) or {
			result.deinit(allocator)
			return err
		}
	}
	return result
}

// OSC 104/105: Reset ANSI Colors
fn parse_reset_ansi_color_alloc(allocator lib_allocator.Allocator, op ColorOperation, data string) !lib_allocator.SegmentedList[ColorRequest] {
	mut result := lib_allocator.SegmentedList[ColorRequest]{}

	if data.len == 0 {
		// If no parameters are given, we reset the full table.
		if op == .osc_104 {
			result.append(allocator, ColorRequest(ColorRequestResetPalette{})) or {
			result.deinit(allocator)
			return err
		}
		} else {
			result.append(allocator, ColorRequest(ColorRequestResetSpecial{})) or {
			result.deinit(allocator)
			return err
		}
		}
		return result
	}

	for color_str in color_tokens(data) {
		color_idx := u16(parse_int_unsigned_decimal(color_str, 511) or { continue })

		target := match op {
			.osc_105 {
				// OSC105 maps directly to the Special enum (0-4)
				if color_idx > 4 {
					continue
				}
				ColorTarget(ColorTargetSpecial{
					color: unsafe { SpecialColor(color_idx) }
				})
			}
			.osc_104 {
				// OSC104 maps 0-255 to palette, 256-260 to special
				if color_idx <= 255 {
					ColorTarget(ColorTargetPalette{
						index: u8(color_idx)
					})
				} else if color_idx >= 256 && color_idx <= 260 {
					ColorTarget(ColorTargetSpecial{
						color: unsafe { SpecialColor(color_idx - 256) }
					})
				} else {
					continue
				}
			}
			else {
				continue
			}
		}

		result.append(allocator, ColorRequest(ColorRequestReset{ target: target })) or {
			result.deinit(allocator)
			return err
		}
	}

	// If nothing was parsed (all invalid), reset the full table
	if result.len == 0 {
		if op == .osc_104 {
			result.append(allocator, ColorRequest(ColorRequestResetPalette{})) or {
			result.deinit(allocator)
			return err
		}
		} else {
			result.append(allocator, ColorRequest(ColorRequestResetSpecial{})) or {
			result.deinit(allocator)
			return err
		}
		}
	}

	return result
}

// OSC 10-19: Get/Set Dynamic Colors
fn parse_get_set_dynamic_color_alloc(allocator lib_allocator.Allocator, start DynamicColor, data string) !lib_allocator.SegmentedList[ColorRequest] {
	// Note: in ANY error scenario below we return the accumulated results.
	// This matches the xterm behavior (see misc.c ChangeColorsRequest)
	mut result := lib_allocator.SegmentedList[ColorRequest]{}
	mut color := start
	for spec_str in color_tokens(data) {
		target := ColorTarget(ColorTargetDynamic{ color: color })

		if spec_str == '?' {
			result.append(allocator, ColorRequest(ColorRequestQuery{ target: target })) or {
			result.deinit(allocator)
			return err
		}
		} else {
			rgb := parse_rgb(spec_str) or { return result }
			result.append(allocator, ColorRequest(ColorRequestSet{
				target: target
				color: rgb
			})) or {
			result.deinit(allocator)
			return err
		}
		}

		// Each successive value uses the next color so long as it exists.
		color = color.next() or { return result }
	}
	return result
}

// OSC 110-119: Reset Dynamic Colors
fn parse_reset_dynamic_color_alloc(allocator lib_allocator.Allocator, color DynamicColor, data string) !lib_allocator.SegmentedList[ColorRequest] {
	mut result := lib_allocator.SegmentedList[ColorRequest]{}
	// xterm behavior: only semicolons are ignored (trailing semicolons ok).
	// Any other content (including whitespace) means the command is invalid.
	if data.len > 0 {
		// Check if there are any non-semicolon characters
		for c in data {
			if c != `;` {
				// xterm does NOT allow any whitespace or other chars
				return result
			}
		}
	}
	result.append(allocator, ColorRequest(ColorRequestReset{
		target: ColorTargetDynamic{ color: color }
	})) or {
			result.deinit(allocator)
			return err
		}
	return result
}

fn parse_color_data(op ColorOperation, data string) []ColorRequest {
	allocator := lib_allocator.default(none)
	mut list := parse_color_data_alloc(allocator, op, data) or { return []ColorRequest{} }
	defer { list.deinit(allocator) }
	mut result := []ColorRequest{cap: list.len}
	for i in 0 .. list.len { result << list.at(i) }
	return result
}

fn parse_get_set_ansi_color(op ColorOperation, data string) []ColorRequest {
	allocator := lib_allocator.default(none)
	mut list := parse_get_set_ansi_color_alloc(allocator, op, data) or { return []ColorRequest{} }
	defer { list.deinit(allocator) }
	mut result := []ColorRequest{cap: list.len}
	for i in 0 .. list.len { result << list.at(i) }
	return result
}

fn parse_reset_ansi_color(op ColorOperation, data string) []ColorRequest {
	allocator := lib_allocator.default(none)
	mut list := parse_reset_ansi_color_alloc(allocator, op, data) or { return []ColorRequest{} }
	defer { list.deinit(allocator) }
	mut result := []ColorRequest{cap: list.len}
	for i in 0 .. list.len { result << list.at(i) }
	return result
}

fn parse_get_set_dynamic_color(start DynamicColor, data string) []ColorRequest {
	allocator := lib_allocator.default(none)
	mut list := parse_get_set_dynamic_color_alloc(allocator, start, data) or { return []ColorRequest{} }
	defer { list.deinit(allocator) }
	mut result := []ColorRequest{cap: list.len}
	for i in 0 .. list.len { result << list.at(i) }
	return result
}

fn parse_reset_dynamic_color(color DynamicColor, data string) []ColorRequest {
	allocator := lib_allocator.default(none)
	mut list := parse_reset_dynamic_color_alloc(allocator, color, data) or { return []ColorRequest{} }
	defer { list.deinit(allocator) }
	mut result := []ColorRequest{cap: list.len}
	for i in 0 .. list.len { result << list.at(i) }
	return result
}

// str returns the string representation of a ColorOperation.
pub fn (op ColorOperation) str() string {
	return match op {
		.osc_4 { 'osc_4' }
		.osc_5 { 'osc_5' }
		.osc_10 { 'osc_10' }
		.osc_11 { 'osc_11' }
		.osc_12 { 'osc_12' }
		.osc_13 { 'osc_13' }
		.osc_14 { 'osc_14' }
		.osc_15 { 'osc_15' }
		.osc_16 { 'osc_16' }
		.osc_17 { 'osc_17' }
		.osc_18 { 'osc_18' }
		.osc_19 { 'osc_19' }
		.osc_104 { 'osc_104' }
		.osc_105 { 'osc_105' }
		.osc_110 { 'osc_110' }
		.osc_111 { 'osc_111' }
		.osc_112 { 'osc_112' }
		.osc_113 { 'osc_113' }
		.osc_114 { 'osc_114' }
		.osc_115 { 'osc_115' }
		.osc_116 { 'osc_116' }
		.osc_117 { 'osc_117' }
		.osc_118 { 'osc_118' }
		.osc_119 { 'osc_119' }
	}
}
