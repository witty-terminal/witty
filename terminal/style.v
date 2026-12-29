module terminal

import internal_hash

// --- Original Ghostty Comments Start: src/terminal/style.zig
//
// Source: /Users/alexander/code/3rd/ghostty/src/terminal/style.zig
//
// The unique identifier for a style. This is at most the number of cells
// that can fit into a terminal page.
// The Id to use for default styling.
// The style attributes for a cell.
// Various colors, all self-explanatory.
// On/off attributes that don't require much bit width so we use
// a packed struct to make this take up significantly less space.
// The color for an SGR attribute. A color can come from multiple
// sources so we use this to track the source plus color value so that
// we can properly react to things like palette changes.
// True if the color is equal to another color.
// Formatting to make debug logs easier to read
// by only including non-default attributes.
// True if the style is the default style.
// True if the style is equal to another style.
// Returns the bg color for a cell with this style given the cell
// that has this style and the palette to use.
//
// Note that generally if a cell is a color-only cell, it SHOULD
// only have the default style, but this is meant to work with the
// default style as well.
// The default color to use if the style doesn't specify a
// foreground color and no configuration options override
// it.
// The current color palette. Required to map palette indices to
// real color values.
// If specified, the color to use for bold text.
// Returns the fg color for a cell with this style given the palette
// and various configuration options.
// Note we don't pull the bold check to the top-level here because
// we don't want to duplicate the conditional multiple times since
// certain colors require more checks (e.g. `bold_is_bright`).
// Returns the underline color for this style.
// Returns a bg-color only cell from this style, if it exists.
// Formatting to make debug logs easier to read
// by only including non-default attributes.
// Returns a formatter that renders this style as VT sequences,
// to be used with `{f}`. This always resets the style first `\x1b[0m`
// since a style is meant to be fully self-contained.
//
// For individual styles, this always emits multiple SGR sequences
// (i.e. an individual `\x1b[<stuff>m` for each attribute) rather than
// trying to combine them into a single sequence. We do this because
// terminals have varying levels of support for combined sequences
// especially with mixed separators (e.g. `:` vs `;`).
// Returns a formatter that renders this style as inline CSS properties,
// to be used with `{f}`. The output is a valid CSS style string suitable
// for use in a `style` attribute (e.g., "color: rgb(255, 0, 0); font-weight: bold;").
//
// Palette colors are emitted as CSS variables like `var(--vt-palette-N)`.
// If set, palette colors will be emitted as RGB values instead of
// palette indices. This is useful when you want to capture the
// exact colors at formatting time rather than relying on the
// terminal's palette.
// Always reset the style. Styles are fully self-contained.
// Even if this style is empty, then that means we want to go
// back to the default.
// Our flags
// Various RGB colors.
// If set, palette colors will be emitted as RGB values instead of
// CSS variables. This is useful when you want to capture the exact
// colors at formatting time rather than relying on CSS variables.
// Colors
// Text decoration line
// Text decoration style
// `PackedStyle` represents the same data as `Style` but without padding,
// which is necessary for hashing via re-interpretation of the underlying
// bytes.
//
// `Style` is still preferred for everything else as it has type-safety
// when using the `Color` tagged union.
//
// Empirical testing shows that storing all of the tags first and then the
// data provides a better layout for serializing into and is faster on
// benchmarks.
// After https://github.com/ziglang/zig/issues/19754 is implemented,
// it will be an compiler-error to have packed union fields of
// differing size.
//
// For now we just need to be careful not to accidentally introduce
// padding.
// We pack the style in to 128 bits, fold it to 64 bits,
// then use std.hash.int to make it sufficiently uniform.
// Add style
// Second add should return the same metadata.
// Look it up
// Add a second style
// Look it up
// Ref count
// Release
// We added the first one twice, so
// We want to support at least this many styles without overflowing.
//
// --- Original Ghostty Comments End: src/terminal/style.zig

// Style methods for CellStyle.
//
// Source: style.zig
//
// These methods complement the CellStyle struct defined in types.v,
// adding color resolution, equality checks, and hashing functionality.
// The VT and HTML formatting is handled by formatter.v.

// ============================================================
// Style ID
// ============================================================

// The unique identifier for a style. This is at most the number of cells
// that can fit into a terminal page.
// Note: default_style_id is defined in types.v as u32(0).

// ============================================================
// FgOpts - options for foreground color resolution
// ============================================================

// FgOpts provides the configuration needed to resolve a foreground color
// from a style, accounting for bold/bright behavior and palette lookup.
pub struct FgOpts {
pub:
	// The default color to use if the style doesn't specify a
	// foreground color and no configuration options override it.
	default_color RGB
	// The current color palette. Required to map palette indices to
	// real color values.
	palette [256]RGB
	// If specified, the color to use for bold text.
	bold_color ?BoldColor
}

// ============================================================
// CellStyle color resolution methods
// ============================================================

// Canonical 32-bit packing for StyleColor: [tag:8 | payload:24].
// None = 0, Palette(i) = 1 | (i << 8), Rgb(r,g,b) = 2 | (r<<8)|(g<<16)|(b<<24).
@[inline]
fn pack_style_color(color StyleColor) u32 {
	return match color {
		StyleColorNone {
			u32(0)
		}
		StyleColorPalette {
			u32(1) | (u32((color as StyleColorPalette).index) << 8)
		}
		StyleColorRgb {
			rgb := (color as StyleColorRgb).rgb
			u32(2) | (u32(rgb.r) << 8) | (u32(rgb.g) << 16) | (u32(rgb.b) << 24)
		}
	}
}

@[inline; noalloc]
fn pack_stored_style_color(color StoredStyleColor) u32 {
	return u32(color.tag) | (color.payload << 8)
}

@[inline; noalloc]
fn packed_halves_from_u32(fg u32, bg u32, ul u32, flags u16) (u64, u64) {
	fg64 := u64(fg)
	bg64 := u64(bg)
	ul64 := u64(ul)
	low := (fg64 & 0xff) | ((bg64 & 0xff) << 8) | ((ul64 & 0xff) << 16) | ((fg64 & ~u64(0xff)) << 16) | (((bg64 >> 8) & 0xffff) << 48)
	high := (bg64 >> 24) | (ul64 & ~u64(0xff)) | (u64(flags) << 32)
	return low, high
}

// Returns canonical (low, high) 128-bit packed representation matching
// Ghostty's padding-free u128 style layout.
@[inline]
pub fn (self &CellStyle) packed_halves() (u64, u64) {
	return packed_halves_from_u32(pack_style_color(self.fg_color), pack_style_color(self.bg_color),
		pack_style_color(self.underline_color), self.flags.int())
}

// Returns true if this is the default (empty) style.
@[inline]
pub fn (self &CellStyle) is_default() bool {
	return (u64(self.flags.int()) | u64(pack_style_color(self.fg_color)) | u64(pack_style_color(self.bg_color)) | u64(pack_style_color(self.underline_color))) == 0
}

// Returns true if the style is equal to another style.
@[inline]
pub fn (self &CellStyle) eql(other &CellStyle) bool {
	if self.flags.int() != other.flags.int() {
		return false
	}
	return pack_style_color(self.fg_color) == pack_style_color(other.fg_color)
		&& pack_style_color(self.bg_color) == pack_style_color(other.bg_color)
		&& pack_style_color(self.underline_color) == pack_style_color(other.underline_color)
}

@[inline; noalloc]
pub fn (self StyleColor) tag() ColorType {
	return match self {
		StyleColorNone { .none }
		StyleColorPalette { .palette }
		StyleColorRgb { .rgb }
	}
}

@[inline]
pub fn (self StyleColor) eql(other StyleColor) bool {
	return pack_style_color(self) == pack_style_color(other)
}

// Returns the bg color for a cell with this style given the cell
// that has this style and the palette to use.
//
// Note that generally if a cell is a color-only cell, it SHOULD
// only have the default style, but this is meant to work with the
// default style as well.
@[inline]
pub fn (self &CellStyle) bg(cell &CellData, palette [256]RGB) ?RGB {
	if cell.content_tag == .bg_color_palette {
		return palette[int(cell.color_palette())]
	}
	if cell.content_tag == .bg_color_rgb {
		return RGB{
			r: cell.color_rgb_r()
			g: cell.color_rgb_g()
			b: cell.color_rgb_b()
		}
	}
	return match self.bg_color {
		StyleColorNone { none }
		StyleColorPalette { palette[int((self.bg_color as StyleColorPalette).index)] }
		StyleColorRgb { (self.bg_color as StyleColorRgb).rgb }
	}
}

// Returns the fg color for a cell with this style given the palette
// and various configuration options.
@[inline]
pub fn (self &CellStyle) fg(opts &FgOpts) RGB {
	// Note we don't pull the bold check to the top-level here because
	// we don't want to duplicate the conditional multiple times since
	// certain colors require more checks (e.g. `bold_is_bright`).

	match self.fg_color {
		StyleColorNone {
			if self.flags.bold() {
				if bold := opts.bold_color {
					match bold {
						BoldColorBright {}
						BoldColorColor { return bold.color }
					}
				}
			}
			return opts.default_color
		}
		StyleColorPalette {
			idx := (self.fg_color as StyleColorPalette).index
			if idx < 8 && self.flags.bold() {
				if _ := opts.bold_color {
					return opts.palette[int(idx) + 8]
				}
			}
			return opts.palette[int(idx)]
		}
		StyleColorRgb {
			rgb := (self.fg_color as StyleColorRgb).rgb
			if self.flags.bold() && rgb.eql(opts.default_color) {
				if bold := opts.bold_color {
					match bold {
						BoldColorBright {}
						BoldColorColor { return bold.color }
					}
				}
			}
			return rgb
		}
	}
}

// Returns the underline color for this style.
@[inline]
pub fn (self &CellStyle) underline_color(palette [256]RGB) ?RGB {
	return match self.underline_color {
		StyleColorNone { none }
		StyleColorPalette { palette[int((self.underline_color as StyleColorPalette).index)] }
		StyleColorRgb { (self.underline_color as StyleColorRgb).rgb }
	}
}

// ============================================================
// Style hashing
// ============================================================

// Hash the style for use in hash maps. Ghostty packs the three color tags,
// their active 24-bit payloads, and the flags into a padding-free u128, folds
// its two u64 halves, and applies an integer hash. Constructing those halves
// directly from registers avoids building temporary StoredStyle structs.
@[inline]
pub fn (self &CellStyle) hash() u64 {
	low, high := self.packed_halves()
	return internal_hash.int_u64(low ^ high)
}

// Page style lookups already have packed colors. Hash the payloads directly
// instead of expanding them into sum types and immediately packing them again.
@[inline; noalloc]
fn (self &StoredStyle) hash() u64 {
	low, high := packed_halves_from_u32(pack_stored_style_color(self.fg_color),
		pack_stored_style_color(self.bg_color), pack_stored_style_color(self.underline_color),
		self.flags)
	return internal_hash.int_u64(low ^ high)
}

@[inline]
fn (self StyleColor) data() u64 {
	return u64(pack_style_color(self) >> 8)
}

// ============================================================
// Style VT formatting
// ============================================================

// VTFormatter is the source formatter value specialized to V's string-returning
// formatting convention.
pub struct VTFormatter {
pub mut:
	palette ?[]RGB
pub:
	style &CellStyle = unsafe { nil }
}

// HtmlFormatter is the HTML counterpart to VTFormatter.
pub struct HtmlFormatter {
pub mut:
	palette ?[]RGB
pub:
	style &CellStyle = unsafe { nil }
}

// formatter_vt returns a formatter for this style's VT sequences.
pub fn (self &CellStyle) formatter_vt() VTFormatter {
	return VTFormatter{
		style: unsafe { self }
	}
}

// formatter_html returns a formatter for this style's inline CSS.
pub fn (self &CellStyle) formatter_html() HtmlFormatter {
	return HtmlFormatter{
		style: unsafe { self }
	}
}

pub fn (self VTFormatter) format() string {
	return format_style_vt_with_palette(*self.style, self.palette)
}

pub fn (self HtmlFormatter) format() string {
	return format_style_html_with_palette(*self.style, self.palette)
}

// Returns the VT (SGR) sequence string for this style.
// This always resets the style first with \x1b[0m since a style
// is meant to be fully self-contained.
//
// For individual styles, this always emits multiple SGR sequences
// (i.e. an individual \x1b[<stuff>m for each attribute) rather than
// trying to combine them into a single sequence. We do this because
// terminals have varying levels of support for combined sequences
// especially with mixed separators (e.g. : vs ;).
pub fn (self &CellStyle) format_vt() string {
	return self.formatter_vt().format()
}

// Returns the VT sequence string with palette resolution.
pub fn (self &CellStyle) format_vt_with_palette(palette []RGB) string {
	mut formatter := self.formatter_vt()
	formatter.palette = palette
	return formatter.format()
}

// Returns the inline CSS properties string for this style.
// The output is a valid CSS style string suitable for use in a style
// attribute (e.g., "color: rgb(255, 0, 0); font-weight: bold;").
//
// Palette colors are emitted as CSS variables like var(--vt-palette-N).
pub fn (self &CellStyle) format_html() string {
	return self.formatter_html().format()
}

// Returns the inline CSS with palette resolution.
pub fn (self &CellStyle) format_html_with_palette(palette []RGB) string {
	mut formatter := self.formatter_html()
	formatter.palette = palette
	return formatter.format()
}

// ============================================================
// RGB equality helper
// ============================================================

// Returns true if two RGB colors are equal.
@[inline; noalloc]
pub fn (self RGB) eql(other RGB) bool {
	return self.r == other.r && self.g == other.g && self.b == other.b
}

// Ghostty exports its style-specialized RefCountedSet as `style.Set`.
// StyleSet is the V specialization used by Page, so expose the same public
// name without duplicating the implementation.
pub type Set = StyleSet
