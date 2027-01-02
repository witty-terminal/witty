module terminal

import math

fn abs_int(a int) int {
	return if a < 0 { -a } else { a }
}

fn assert_rgb_near(actual RGB, expected RGB, tol int) {
	assert abs_int(int(actual.r) - int(expected.r)) <= tol, 'r mismatch: ${actual} vs ${expected}'
	assert abs_int(int(actual.g) - int(expected.g)) <= tol, 'g mismatch: ${actual} vs ${expected}'
	assert abs_int(int(actual.b) - int(expected.b)) <= tol, 'b mismatch: ${actual} vs ${expected}'
}

fn test_parse_css_color_oklch_reference_primaries_and_grays() {
	assert parse_css_color('oklch(0 0 0)') or { panic('expected black') } == RGB{0, 0, 0}
	assert parse_css_color('oklch(1 0 0)') or { panic('expected white') } == RGB{255, 255, 255}
	assert parse_css_color('oklch(100% 0 180)') or { panic('expected white') } == RGB{255, 255, 255}
	assert parse_css_color('oklch(0% 0 180)') or { panic('expected black') } == RGB{0, 0, 0}

	// sRGB mid-gray (#808080) in OKLCH is approximately L=0.5999, C=0.
	gray := parse_css_color('oklch(0.5999 0 0)') or { panic('expected gray') }
	assert_rgb_near(gray, RGB{128, 128, 128}, 1)

	// Reference sRGB primaries in OKLCH (CSS Color 4 / OKLab).
	red := parse_css_color('oklch(0.627955 0.257683 29.233885)') or { panic('expected red') }
	assert_rgb_near(red, RGB{255, 0, 0}, 2)

	green := parse_css_color('oklch(0.86644 0.294827 142.495339)') or { panic('expected green') }
	assert_rgb_near(green, RGB{0, 255, 0}, 2)

	blue := parse_css_color('oklch(0.452014 0.313214 264.052021)') or { panic('expected blue') }
	assert_rgb_near(blue, RGB{0, 0, 255}, 2)

	// Case-insensitive function name and surrounding whitespace.
	upper := parse_css_color('  OKLCH(0.627955 0.257683 29.233885deg)  ') or {
		panic('expected uppercase oklch')
	}
	assert upper == red
}

fn test_parse_css_color_oklch_units_and_hue_wrap() {
	base := parse_css_color('oklch(0.7 0.15 180deg)') or { panic('expected base') }
	unitless := parse_css_color('oklch(0.7 0.15 180)') or { panic('expected unitless') }
	rad := parse_css_color('oklch(0.7 0.15 3.141592653589793rad)') or { panic('expected rad') }
	grad := parse_css_color('oklch(0.7 0.15 200grad)') or { panic('expected grad') }
	turn := parse_css_color('oklch(0.7 0.15 0.5turn)') or { panic('expected turn') }
	neg := parse_css_color('oklch(0.7 0.15 -180deg)') or { panic('expected neg') }
	wrapped := parse_css_color('oklch(0.7 0.15 540deg)') or { panic('expected wrapped') }
	pct := parse_css_color('oklch(70% 37.5% 180)') or { panic('expected pct') }

	assert unitless == base
	assert_rgb_near(rad, base, 1)
	assert grad == base
	assert turn == base
	assert neg == base
	assert wrapped == base
	assert pct == base
}

fn test_bradford_d50_to_d65_white_point() {
	d65 := xyz_d50_to_d65(Vec3{ a: d50_x, b: d50_y, c: d50_z })
	expected_d65_x := 0.3127 / 0.3290
	expected_d65_z := (1.0 - 0.3127 - 0.3290) / 0.3290
	assert math.abs(d65.a - expected_d65_x) < 1e-4
	assert math.abs(d65.b - 1.0) < 1e-4
	assert math.abs(d65.c - expected_d65_z) < 1e-4
}

fn test_parse_css_color_lab_reference_and_percentages() {
	assert parse_css_color('lab(0 0 0)') or { panic('expected black') } == RGB{0, 0, 0}
	assert parse_css_color('lab(100 0 0)') or { panic('expected white') } == RGB{255, 255, 255}
	assert parse_css_color('lab(100% 0% 0%)') or { panic('expected white') } == RGB{255, 255, 255}

	// sRGB mid-gray (#808080) in D50 Lab is approximately L=53.585, a=0, b=0.
	gray := parse_css_color('lab(53.585 0 0)') or { panic('expected gray') }
	assert_rgb_near(gray, RGB{128, 128, 128}, 1)

	// Reference sRGB primaries in D50 Lab (CSS Color 4).
	red := parse_css_color('lab(54.2917 80.8125 69.8851)') or { panic('expected red') }
	assert_rgb_near(red, RGB{255, 0, 0}, 2)

	green := parse_css_color('lab(87.8181 -79.2873 80.9902)') or { panic('expected green') }
	assert_rgb_near(green, RGB{0, 255, 0}, 2)

	blue := parse_css_color('lab(29.5676 68.2986 -112.0294)') or { panic('expected blue') }
	assert_rgb_near(blue, RGB{0, 0, 255}, 2)

	// Lab percentage scaling: 100% a/b == 125.
	pct := parse_css_color('LAB(50% 40% -20%)') or { panic('expected lab pct') }
	num := parse_css_color('lab(50 50 -25)') or { panic('expected lab num') }
	assert pct == num
}

fn test_css_color_out_of_gamut_uses_binary_search_mapping() {
	// High-chroma out-of-gamut colors should map smoothly inside sRGB without
	// hard clipping channels naively.
	vivid_green := oklch_to_linear_srgb(0.85, 0.37, 145.0)
	assert !in_srgb_gamut(vivid_green)

	mapped := gamut_map_oklch_to_srgb(0.85, 0.37, 145.0)
	naive_clipped := linear_srgb_to_rgb(clip_linear_srgb(vivid_green))

	// Mapped color must be valid 8-bit sRGB and differ from naive clipping or
	// preserve OKLab lightness closer to the requested 0.85.
	mapped_lin := Vec3{
		a: srgb_channel_to_linear(f64(mapped.r) / 255.0)
		b: srgb_channel_to_linear(f64(mapped.g) / 255.0)
		c: srgb_channel_to_linear(f64(mapped.b) / 255.0)
	}
	naive_lin := Vec3{
		a: srgb_channel_to_linear(f64(naive_clipped.r) / 255.0)
		b: srgb_channel_to_linear(f64(naive_clipped.g) / 255.0)
		c: srgb_channel_to_linear(f64(naive_clipped.b) / 255.0)
	}
	mapped_l := linear_srgb_to_oklab(mapped_lin).a
	naive_l := linear_srgb_to_oklab(naive_lin).a
	assert math.abs(mapped_l - 0.85) <= math.abs(naive_l - 0.85) + 0.02

	// Out-of-gamut Lab color also maps cleanly.
	lab_oog := parse_css_color('lab(70 120 100)') or { panic('expected mapped lab') }
	assert lab_oog.r > 0
}

fn srgb_channel_to_linear(v f64) f64 {
	if v > 0.04045 {
		return math.pow((v + 0.055) / 1.055, 2.4)
	}
	return v / 12.92
}

fn test_parse_css_color_rejects_invalid_and_non_finite() {
	invalid := [
		'',
		'oklch()',
		'oklch(0.5 0.1)',
		'oklch(0.5 0.1 120 0.5)',
		'oklch(0.5, 0.1, 120)',
		'oklch(0.5 0.1 120 / 0.5)',
		'oklch(0.5 0.1 50%)',
		'oklch(0.5 -0.1 120)',
		'oklch(NaN 0.1 120)',
		'oklch(0.5 Inf 120)',
		'oklch(0.5 0.1 -Inf)',
		'oklch(0.5 0.1 120px)',
		'oklch(0.5 0.1 120) extra',
		'oklch(1. 0.1 120)',
		'oklch(1e 0.1 120)',
		'lab()',
		'lab(50 20)',
		'lab(50, 20, 30)',
		'lab(50 20 30 / 1)',
		'lab(50 NaN 30)',
		'lab(Inf 20 30)',
		'lab(50 20 30deg)',
		'rgb(1 2 3)',
		'hsl(120 100% 50%)',
	]
	for s in invalid {
		assert parse_css_color(s) == none, 'expected rejection for "${s}"'
	}
}
