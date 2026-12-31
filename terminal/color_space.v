module terminal

// Clean-room implementation of CSS Color Module Level 4 oklch() and lab()
// parsing, Bradford D50 -> D65 chromatic adaptation, and OKLCH binary-search
// gamut mapping to 8-bit sRGB.
//
// References (public specifications):
// - W3C CSS Color Module Level 4: https://www.w3.org/TR/css-color-4/
// - Bjorn Ottosson's OKLab color space: https://bottosson.github.io/posts/oklab/

import math
import strconv

const oklch_max_chroma_pct = 0.4
const lab_max_ab_pct = 125.0
const gamut_jnd = 0.02
const gamut_epsilon = 0.0001
const gamut_max_iters = 32

// CIE D50 white point derived from CSS Color 4 chromaticity (0.3457, 0.3585).
const d50_x = 0.3457 / 0.3585
const d50_y = 1.0
const d50_z = (1.0 - 0.3457 - 0.3585) / 0.3585

const lab_kappa = 24389.0 / 27.0
const lab_epsilon = 216.0 / 24389.0

struct Vec3 {
	a f64
	b f64
	c f64
}

struct ParsedCssValue {
	value f64
	unit  string
}

// parse_css_color parses a CSS Color 4 oklch(...) or lab(...) notation and
// returns a gamut-mapped 8-bit sRGB color. Returns none for any malformed,
// non-finite, or unsupported input.
pub fn parse_css_color(input string) ?RGB {
	trimmed := input.trim(' \t\r\n')
	if trimmed.len < 6 || !trimmed.ends_with(')') {
		return none
	}
	open_idx := trimmed.index_u8(`(`)
	if open_idx <= 0 {
		return none
	}
	func_name := trimmed[..open_idx].to_lower()
	body := trimmed[open_idx + 1..trimmed.len - 1]
	return match func_name {
		'oklch' { parse_oklch(body) }
		'lab' { parse_lab(body) }
		else { none }
	}
}

fn parse_oklch(body string) ?RGB {
	tokens := split_css_color_args(body) or { return none }
	l_val := parse_css_component(tokens[0]) or { return none }
	c_val := parse_css_component(tokens[1]) or { return none }
	h_val := parse_css_component(tokens[2]) or { return none }

	mut l := match l_val.unit {
		'' { l_val.value }
		'%' { l_val.value / 100.0 }
		else { return none }
	}
	c := match c_val.unit {
		'' { c_val.value }
		'%' { (c_val.value / 100.0) * oklch_max_chroma_pct }
		else { return none }
	}
	// Reject negative chroma per issue #171 (C >= 0).
	if c < 0.0 || !is_finite(l) || !is_finite(c) {
		return none
	}
	h_deg := parse_hue_degrees(h_val) or { return none }
	if l < 0.0 {
		l = 0.0
	} else if l > 1.0 {
		l = 1.0
	}
	return gamut_map_oklch_to_srgb(l, c, h_deg)
}

fn parse_lab(body string) ?RGB {
	tokens := split_css_color_args(body) or { return none }
	l_val := parse_css_component(tokens[0]) or { return none }
	a_val := parse_css_component(tokens[1]) or { return none }
	b_val := parse_css_component(tokens[2]) or { return none }

	mut l := match l_val.unit {
		'', '%' { l_val.value }
		else { return none }
	}
	a := match a_val.unit {
		'' { a_val.value }
		'%' { (a_val.value / 100.0) * lab_max_ab_pct }
		else { return none }
	}
	b := match b_val.unit {
		'' { b_val.value }
		'%' { (b_val.value / 100.0) * lab_max_ab_pct }
		else { return none }
	}
	if !is_finite(l) || !is_finite(a) || !is_finite(b) {
		return none
	}
	if l < 0.0 {
		l = 0.0
	} else if l > 100.0 {
		l = 100.0
	}
	lin := lab_d50_to_linear_srgb(l, a, b)
	if in_srgb_gamut(lin) {
		return linear_srgb_to_rgb(lin)
	}
	oklab := linear_srgb_to_oklab(lin)
	oklch := oklab_to_oklch(oklab)
	return gamut_map_oklch_to_srgb(clamp01(oklch.a), oklch.b, oklch.c)
}

// split_css_color_args splits space-separated CSS Color 4 arguments and
// requires exactly 3 tokens. Commas, slash alpha, and extra tokens are
// rejected consistently with ColorRGB (which carries no alpha channel).
fn split_css_color_args(body string) ?[3]string {
	mut out := [3]string{}
	mut count := 0
	mut i := 0
	for i < body.len {
		for i < body.len && is_css_space(body[i]) {
			i++
		}
		if i >= body.len {
			break
		}
		start := i
		for i < body.len && !is_css_space(body[i]) {
			ch := body[i]
			if ch == `,` || ch == `/` || ch == `(` || ch == `)` {
				return none
			}
			i++
		}
		if count >= 3 {
			return none
		}
		out[count] = body[start..i]
		count++
	}
	if count != 3 {
		return none
	}
	return out
}

fn is_css_space(ch u8) bool {
	return ch == ` ` || ch == `\t` || ch == `\n` || ch == `\r` || ch == `\f`
}

fn is_ascii_digit(ch u8) bool {
	return ch >= `0` && ch <= `9`
}

fn is_finite(v f64) bool {
	return !math.is_nan(v) && !math.is_inf(v, 0)
}

fn clamp01(v f64) f64 {
	if v <= 0.0 {
		return 0.0
	}
	if v >= 1.0 {
		return 1.0
	}
	return v
}

// parse_css_component parses a strict CSS <number> followed by an optional
// unit suffix (`%`, `deg`, `rad`, `grad`, `turn`). Non-finite values such as
// NaN or Inf are rejected.
fn parse_css_component(token string) ?ParsedCssValue {
	if token.len == 0 {
		return none
	}
	mut i := 0
	if token[i] == `+` || token[i] == `-` {
		i++
	}
	mut has_digits := false
	for i < token.len && is_ascii_digit(token[i]) {
		has_digits = true
		i++
	}
	if i < token.len && token[i] == `.` {
		i++
		mut has_frac := false
		for i < token.len && is_ascii_digit(token[i]) {
			has_frac = true
			i++
		}
		if !has_frac {
			return none
		}
		has_digits = true
	}
	if !has_digits {
		return none
	}
	if i < token.len && (token[i] == `e` || token[i] == `E`) {
		i++
		if i < token.len && (token[i] == `+` || token[i] == `-`) {
			i++
		}
		mut has_exp := false
		for i < token.len && is_ascii_digit(token[i]) {
			has_exp = true
			i++
		}
		if !has_exp {
			// Disallow malformed exponent prefixes such as `1e` or `1eg`.
			return none
		}
	}
	num_str := token[..i]
	unit := token[i..].to_lower()
	val := strconv.atof64(num_str) or { return none }
	if !is_finite(val) {
		return none
	}
	return ParsedCssValue{
		value: val
		unit:  unit
	}
}

fn parse_hue_degrees(v ParsedCssValue) ?f64 {
	raw_deg := match v.unit {
		'', 'deg' { v.value }
		'rad' { v.value * (180.0 / math.pi) }
		'grad' { v.value * 0.9 }
		'turn' { v.value * 360.0 }
		else { return none }
	}
	if !is_finite(raw_deg) {
		return none
	}
	mut wrapped := math.fmod(raw_deg, 360.0)
	if wrapped < 0.0 {
		wrapped += 360.0
	}
	// Normalize -0.0 to 0.0 for deterministic behavior.
	if wrapped == 0.0 {
		wrapped = 0.0
	}
	return wrapped
}

fn cbrt(v f64) f64 {
	if v < 0.0 {
		return -math.pow(-v, 1.0 / 3.0)
	}
	return math.pow(v, 1.0 / 3.0)
}

fn lab_d50_to_xyz_d50(l f64, a f64, b f64) Vec3 {
	f1 := (l + 16.0) / 116.0
	f0 := a / 500.0 + f1
	f2 := f1 - b / 200.0

	f0_3 := f0 * f0 * f0
	f1_3 := f1 * f1 * f1
	f2_3 := f2 * f2 * f2

	x := if f0_3 > lab_epsilon { f0_3 } else { (116.0 * f0 - 16.0) / lab_kappa }
	y := if l > lab_kappa * lab_epsilon { f1_3 } else { l / lab_kappa }
	z := if f2_3 > lab_epsilon { f2_3 } else { (116.0 * f2 - 16.0) / lab_kappa }

	return Vec3{
		a: x * d50_x
		b: y * d50_y
		c: z * d50_z
	}
}

// xyz_d50_to_d65 applies the CSS Color 4 Bradford chromatic adaptation matrix
// from D50 to D65.
fn xyz_d50_to_d65(xyz Vec3) Vec3 {
	x := xyz.a
	y := xyz.b
	z := xyz.c
	return Vec3{
		a: 0.9554734527042182 * x - 0.023098536874261423 * y + 0.0632593086610217 * z
		b: -0.028369706963208136 * x + 1.0099954580058226 * y + 0.021041398966943008 * z
		c: 0.012314001688319899 * x - 0.020507696433477912 * y + 1.3303659366080753 * z
	}
}

fn xyz_d65_to_linear_srgb(xyz Vec3) Vec3 {
	x := xyz.a
	y := xyz.b
	z := xyz.c
	return Vec3{
		a: 3.2409699419045213 * x - 1.5373831775700935 * y - 0.4986107602930033 * z
		b: -0.9692436362808798 * x + 1.8759675015077206 * y + 0.0415550574071756 * z
		c: 0.0556300796969936 * x - 0.2039769588889765 * y + 1.0569715142428786 * z
	}
}

fn lab_d50_to_linear_srgb(l f64, a f64, b f64) Vec3 {
	return xyz_d65_to_linear_srgb(xyz_d50_to_d65(lab_d50_to_xyz_d50(l, a, b)))
}

fn oklch_to_oklab(l f64, c f64, h_deg f64) Vec3 {
	h_rad := h_deg * (math.pi / 180.0)
	return Vec3{
		a: l
		b: c * math.cos(h_rad)
		c: c * math.sin(h_rad)
	}
}

fn oklab_to_oklch(lab Vec3) Vec3 {
	c := math.sqrt(lab.b * lab.b + lab.c * lab.c)
	mut h := math.atan2(lab.c, lab.b) * (180.0 / math.pi)
	if h < 0.0 {
		h += 360.0
	}
	return Vec3{
		a: lab.a
		b: c
		c: h
	}
}

fn oklab_to_linear_srgb(lab Vec3) Vec3 {
	l_ := lab.a + 0.3963377774 * lab.b + 0.2158037573 * lab.c
	m_ := lab.a - 0.1055613458 * lab.b - 0.0638541728 * lab.c
	s_ := lab.a - 0.0894841775 * lab.b - 1.2914855480 * lab.c

	l := l_ * l_ * l_
	m := m_ * m_ * m_
	s := s_ * s_ * s_

	return Vec3{
		a: 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
		b: -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
		c: -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
	}
}

fn linear_srgb_to_oklab(lin Vec3) Vec3 {
	l := 0.4122214708 * lin.a + 0.5363325363 * lin.b + 0.0514459929 * lin.c
	m := 0.2119034982 * lin.a + 0.6806995451 * lin.b + 0.1073969566 * lin.c
	s := 0.0883024619 * lin.a + 0.2817188376 * lin.b + 0.6299787005 * lin.c

	l_ := cbrt(l)
	m_ := cbrt(m)
	s_ := cbrt(s)

	return Vec3{
		a: 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_
		b: 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_
		c: 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_
	}
}

fn oklch_to_linear_srgb(l f64, c f64, h_deg f64) Vec3 {
	return oklab_to_linear_srgb(oklch_to_oklab(l, c, h_deg))
}

fn in_srgb_gamut(lin Vec3) bool {
	return lin.a >= 0.0 && lin.a <= 1.0 && lin.b >= 0.0 && lin.b <= 1.0 && lin.c >= 0.0
		&& lin.c <= 1.0
}

fn clip_linear_srgb(lin Vec3) Vec3 {
	return Vec3{
		a: clamp01(lin.a)
		b: clamp01(lin.b)
		c: clamp01(lin.c)
	}
}

fn delta_e_ok(x Vec3, y Vec3) f64 {
	dl := x.a - y.a
	da := x.b - y.b
	db := x.c - y.c
	return math.sqrt(dl * dl + da * da + db * db)
}

// gamut_map_oklch_to_srgb implements the CSS Color 4 section 13.2 binary-search
// chroma reduction algorithm with local MINDE and deltaEOK <= 0.02 JND.
fn gamut_map_oklch_to_srgb(l f64, c f64, h_deg f64) RGB {
	if l >= 1.0 {
		return RGB{ r: 255, g: 255, b: 255 }
	}
	if l <= 0.0 {
		return RGB{ r: 0, g: 0, b: 0 }
	}
	origin_lin := oklch_to_linear_srgb(l, c, h_deg)
	if in_srgb_gamut(origin_lin) {
		return linear_srgb_to_rgb(origin_lin)
	}

	mut min_c := 0.0
	mut max_c := c
	mut min_in_gamut := true
	mut clipped := clip_linear_srgb(origin_lin)
	origin_oklab := oklch_to_oklab(l, c, h_deg)
	if delta_e_ok(origin_oklab, linear_srgb_to_oklab(clipped)) < gamut_jnd {
		return linear_srgb_to_rgb(clipped)
	}

	for _ in 0 .. gamut_max_iters {
		if max_c - min_c <= gamut_epsilon {
			break
		}
		chroma := (min_c + max_c) / 2.0
		current_lin := oklch_to_linear_srgb(l, chroma, h_deg)
		if min_in_gamut && in_srgb_gamut(current_lin) {
			min_c = chroma
			continue
		}
		clipped = clip_linear_srgb(current_lin)
		current_oklab := oklch_to_oklab(l, chroma, h_deg)
		e := delta_e_ok(current_oklab, linear_srgb_to_oklab(clipped))
		if e < gamut_jnd {
			if gamut_jnd - e < gamut_epsilon {
				break
			}
			min_in_gamut = false
			min_c = chroma
		} else {
			max_c = chroma
		}
	}
	return linear_srgb_to_rgb(clipped)
}

fn linear_to_srgb_channel(v f64) f64 {
	if v <= 0.0 {
		return 0.0
	}
	if v >= 1.0 {
		return 1.0
	}
	if v > 0.0031308 {
		return 1.055 * math.pow(v, 1.0 / 2.4) - 0.055
	}
	return 12.92 * v
}

fn linear_srgb_to_rgb(lin Vec3) RGB {
	return RGB{
		r: u8(math.round(clamp01(linear_to_srgb_channel(lin.a)) * 255.0))
		g: u8(math.round(clamp01(linear_to_srgb_channel(lin.b)) * 255.0))
		b: u8(math.round(clamp01(linear_to_srgb_channel(lin.c)) * 255.0))
	}
}
