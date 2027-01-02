module macos_bridge

import math

fn test_progress_tint_oklab_matches_the_direct_matrices_and_round_trips() {
	rgb := ProgressTintRGB{r: 0.2, g: 0.45, b: 0.9}
	lab := progress_tint_to_oklab(rgb)
	// Ottosson's linear-sRGB to Oklab matrices, evaluated directly.
	l := math.cbrt(0.4122214708 * 0.2 + 0.5363325363 * 0.45 + 0.0514459929 * 0.9)
	m := math.cbrt(0.2119034982 * 0.2 + 0.6806995451 * 0.45 + 0.1073969566 * 0.9)
	s := math.cbrt(0.0883024619 * 0.2 + 0.2817188376 * 0.45 + 0.6299787005 * 0.9)
	assert lab.l == f32(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s)
	assert lab.a == f32(1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s)
	assert lab.b == f32(0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
	back := progress_tint_from_oklab(lab)
	assert math.abs(back.r - rgb.r) < 1e-5
	assert math.abs(back.g - rgb.g) < 1e-5
	assert math.abs(back.b - rgb.b) < 1e-5
}
