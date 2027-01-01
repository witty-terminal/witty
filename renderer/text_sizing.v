module renderer

import font
import math
import terminal

// TextSizingLayout holds computed pixel metrics, alignment offsets, and clip
// bounds for rendering an OSC 66 scaled text span.
pub struct TextSizingLayout {
pub:
	scale          f32 = 1.0
	box_width_px   u32
	box_height_px  u32
	offset_x       i32
	offset_y       i32
	clip_width_px  u32
	clip_height_px u32
}

// compute_text_sizing_layout resolves integer + fractional OSC 66 sizing
// parameters and vertical/horizontal alignment against the active cell metrics.
pub fn compute_text_sizing_layout(span terminal.TextSizingSpan, metrics font.Metrics) TextSizingLayout {
	base_scale := if span.scale == 0 {
		f32(1.0)
	} else if span.scale > 7 {
		f32(7.0)
	} else {
		f32(span.scale)
	}
	mut frac := f32(1.0)
	if span.numerator > 0 && span.denominator > 0 {
		frac = f32(span.numerator) / f32(span.denominator)
	}
	mut eff_scale := base_scale * frac
	if eff_scale < f32(0.25) {
		eff_scale = f32(0.25)
	} else if eff_scale > f32(7.0) {
		eff_scale = f32(7.0)
	}

	cell_w := if metrics.cell_width > 0 { f32(metrics.cell_width) } else { f32(8.0) }
	cell_h := if metrics.cell_height > 0 { f32(metrics.cell_height) } else { f32(16.0) }
	width_cells := if span.width > 0 { f32(span.width) } else { base_scale }

	box_w := u32(math.max(1.0, math.round(f64(cell_w * width_cells))))
	box_h := u32(math.max(1.0, math.round(f64(cell_h * base_scale))))
	scaled_w := u32(math.max(1.0, math.round(f64(cell_w * eff_scale))))
	scaled_h := u32(math.max(1.0, math.round(f64(cell_h * eff_scale))))

	clip_w := if scaled_w < box_w { scaled_w } else { box_w }
	clip_h := if scaled_h < box_h { scaled_h } else { box_h }

	dx := match span.halign {
		.left { i32(0) }
		.right { i32(box_w) - i32(clip_w) }
		.center { (i32(box_w) - i32(clip_w)) / 2 }
	}
	dy := match span.valign {
		.top { i32(0) }
		.bottom { i32(box_h) - i32(clip_h) }
		.center { (i32(box_h) - i32(clip_h)) / 2 }
	}

	return TextSizingLayout{
		scale:          eff_scale
		box_width_px:   box_w
		box_height_px:  box_h
		offset_x:       dx
		offset_y:       dy
		clip_width_px:  clip_w
		clip_height_px: clip_h
	}
}

// scaled_font_metrics returns font.Metrics scaled proportionally for an OSC 66
// glyph so rasterization targets the scaled pixel size directly.
pub fn scaled_font_metrics(metrics font.Metrics, layout TextSizingLayout) font.Metrics {
	if math.abs(f64(layout.scale - 1.0)) < 0.001 {
		return metrics
	}
	scale := layout.scale
	mut out := metrics
	out.cell_width = u32(math.max(1.0, math.round(f64(f32(metrics.cell_width) * scale))))
	out.cell_height = u32(math.max(1.0, math.round(f64(f32(metrics.cell_height) * scale))))
	out.cell_baseline = i32(math.round(f64(f32(metrics.cell_baseline) * scale)))
	out.underline_position = i32(math.round(f64(f32(metrics.underline_position) * scale)))
	out.strikethrough_position = i32(math.round(f64(f32(metrics.strikethrough_position) * scale)))
	return out
}

fn lookup_text_sizing(spans map[u64]terminal.TextSizingSpan, x u16, y u16) ?terminal.TextSizingSpan {
	if spans.len == 0 {
		return none
	}
	key := (u64(y) << 16) | u64(x)
	if direct := spans[key] {
		return direct
	}
	return none
}
