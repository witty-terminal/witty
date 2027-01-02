module renderer

import font
import math
import osc
import terminal

fn test_osc66_text_sizing_layout_and_scaled_metrics() ! {
	base := font.Metrics{
		cell_width:             8
		cell_height:            16
		cell_baseline:          12
		underline_position:     14
		strikethrough_position: 8
	}

	// Scale=1 identity layout.
	l1 := compute_text_sizing_layout(terminal.TextSizingSpan{ scale: 1 }, base)
	assert math.abs(f64(l1.scale - 1.0)) < 0.001
	assert l1.box_width_px == 8
	assert l1.box_height_px == 16
	assert l1.offset_x == 0
	assert l1.offset_y == 0
	m1 := scaled_font_metrics(base, l1)
	assert m1.cell_width == 8
	assert m1.cell_height == 16

	// Scale=2, fractional n=1/d=2 -> effective 1.0x centered inside 4x2 cell box.
	l_frac := compute_text_sizing_layout(terminal.TextSizingSpan{
		scale:       2
		width:       4
		numerator:   1
		denominator: 2
		valign:      osc.KittyTextSizingVAlign.center
		halign:      osc.KittyTextSizingHAlign.center
	}, base)
	assert math.abs(f64(l_frac.scale - 1.0)) < 0.001
	assert l_frac.box_width_px == 32
	assert l_frac.box_height_px == 32
	assert l_frac.clip_width_px == 8
	assert l_frac.clip_height_px == 16
	assert l_frac.offset_x == 12
	assert l_frac.offset_y == 8

	// Scale=3 bottom-right alignment and proportional font metric scaling.
	l3 := compute_text_sizing_layout(terminal.TextSizingSpan{
		scale:  3
		width:  4
		valign: osc.KittyTextSizingVAlign.bottom
		halign: osc.KittyTextSizingHAlign.right
	}, base)
	assert math.abs(f64(l3.scale - 3.0)) < 0.001
	assert l3.box_width_px == 32
	assert l3.box_height_px == 48
	assert l3.offset_x == 8
	assert l3.offset_y == 0
	m3 := scaled_font_metrics(base, l3)
	assert m3.cell_width == 24
	assert m3.cell_height == 48
	assert m3.cell_baseline == 36

	// Oversized fractional scale (n=3/d=1 at scale=3) clips safely to box bounds.
	l_clip := compute_text_sizing_layout(terminal.TextSizingSpan{
		scale:       3
		width:       2
		numerator:   3
		denominator: 1
	}, base)
	assert l_clip.scale == 7.0
	assert l_clip.clip_width_px == l_clip.box_width_px
	assert l_clip.clip_height_px == l_clip.box_height_px

	// End-to-end Terminal OSC 66 -> text_sizing_span_covering -> layout.
	mut t := terminal.Terminal.init(terminal.Options{ cols: 30, rows: 6 })!
	defer { t.deinit() }
	mut s := terminal.Stream.init_alloc[terminal.ReadonlyHandler](voidptr(1),
		terminal.ReadonlyHandler.init(mut t))
	defer { s.deinit() }
	s.next_slice('\x1b]66;s=2:w=3:v=2:h=2;Hi\x07'.bytes())!
	span := t.screens.active.text_sizing_span_covering(2, 0) or {
		assert false, 'expected spanning OSC 66 metadata at (2, 0)'
		return
	}
	assert span.scale == 2
	assert span.start_x == 0
	assert span.cols_used == 6
	le := compute_text_sizing_layout(span, base)
	assert le.box_width_px == 24
	assert le.box_height_px == 32
}
