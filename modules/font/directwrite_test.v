module font

import math

fn test_directwrite_backend_queries() {
	assert Backend.directwrite.has_directwrite()
	assert !Backend.directwrite.has_freetype()
	assert !Backend.directwrite.has_coretext()
	assert !Backend.directwrite.has_fontconfig()
	assert !Backend.directwrite.has_harfbuzz()
	assert !Backend.fontconfig_freetype.has_directwrite()
}

fn test_directwrite_dpi_scaling_factors() {
	// 12 pt at 96 DPI (100%) = 16 px.
	assert math.abs(dwrite_scale_points_to_px(12.0, 1.0) - 16.0) < 0.001
	assert math.abs(dwrite_scale_points_to_px(12.0, 1.25) - 20.0) < 0.001
	assert math.abs(dwrite_scale_points_to_px(12.0, 1.5) - 24.0) < 0.001
	assert math.abs(dwrite_scale_points_to_px(12.0, 2.0) - 32.0) < 0.001
	// Non-positive DPI scale falls back safely to 1.0.
	assert math.abs(dwrite_scale_points_to_px(12.0, 0.0) - 16.0) < 0.001
}

fn test_directwrite_rendering_mode_and_cleartype_conversion() {
	assert dwrite_select_rendering_mode(1.0, true) == .cleartype_natural_symmetric
	assert dwrite_select_rendering_mode(1.5, true) == .cleartype_natural_symmetric
	assert dwrite_select_rendering_mode(2.0, true) == .grayscale
	assert dwrite_select_rendering_mode(1.0, false) == .grayscale

	cov := dwrite_cleartype_to_coverage([u8(255), 255, 255, 0, 0, 0, 0, 255, 0])
	assert cov.len == 3
	assert cov[0] == 255
	assert cov[1] == 0
	assert cov[2] >= 149 && cov[2] <= 151
}

fn test_directwrite_fallback_and_family_matching() {
	assert dwrite_preferred_fallback_families(0x1F680)[0] == 'Segoe UI Emoji'
	assert dwrite_preferred_fallback_families(0x4E2D)[0] == 'Yu Gothic UI'
	assert dwrite_preferred_fallback_families(0xAC00)[0] == 'Malgun Gothic'
	assert dwrite_preferred_fallback_families(0x3042)[0] == 'Yu Gothic UI'
	assert dwrite_preferred_fallback_families(0x0915)[0] == 'Nirmala UI'
	assert dwrite_preferred_fallback_families(`A`)[0] == 'Cascadia Mono'

	candidates := ['Consolas', 'Cascadia Mono', 'Segoe UI Emoji']
	assert (dwrite_normalize_family_match('cascadia mono', candidates) or { '' }) == 'Cascadia Mono'
	assert dwrite_normalize_family_match('Missing Font', candidates) == none
}

fn test_discover_directwrite_backend_dispatch_and_fallback() {
	mut disc := Discover.init_backend(.directwrite)
	defer { disc.deinit() }
	assert disc.backend == .directwrite
	assert disc.fallback_families_for(0x1F680)[0] == 'Segoe UI Emoji'
	$if !windows {
		assert !disc.using_directwrite()
	}
}
