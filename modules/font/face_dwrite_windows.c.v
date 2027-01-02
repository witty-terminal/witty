module font

$if windows {
	// DWriteFace models a DirectWrite font face configured with ClearType or
	// grayscale rendering at the active Windows monitor DPI scale factor.
	pub struct DWriteFace {
	pub mut:
		family         string
		size_pt        f64
		dpi_scale      f64 = 1.0
		rendering_mode DWriteRenderingMode
		subpixel       bool = true
	}

	pub fn DWriteFace.init(family string, size_pt f64, dpi_scale f64, subpixel bool) DWriteFace {
		effective_dpi := if dpi_scale > 0.0 { dpi_scale } else { 1.0 }
		return DWriteFace{
			family:         family
			size_pt:        size_pt
			dpi_scale:      effective_dpi
			rendering_mode: dwrite_select_rendering_mode(effective_dpi, subpixel)
			subpixel:       subpixel
		}
	}

	pub fn (f &DWriteFace) pixel_size() f64 {
		return dwrite_scale_points_to_px(f.size_pt, f.dpi_scale)
	}

	pub fn (mut f DWriteFace) set_dpi_scale(dpi_scale f64) {
		f.dpi_scale = if dpi_scale > 0.0 { dpi_scale } else { 1.0 }
		f.rendering_mode = dwrite_select_rendering_mode(f.dpi_scale, f.subpixel)
	}
}
