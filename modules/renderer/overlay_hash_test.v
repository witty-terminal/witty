module renderer

fn test_overlay_content_hash_detects_changes() {
	mut ov := Overlay{
		cell_size: CellSize{
			width:  8
			height: 16
		}
		surface:   OverlaySurface{
			width:  4
			height: 2
			pixels: []u32{len: 8}
		}
	}
	base := ov.content_hash([.highlight_hyperlinks])
	assert base != 0
	assert base == ov.content_hash([.highlight_hyperlinks])
	assert base != ov.content_hash([])
	assert base != ov.content_hash([.semantic_prompts])
	assert ov.content_hash([.highlight_hyperlinks, .semantic_prompts]) != ov.content_hash([
		.semantic_prompts,
		.highlight_hyperlinks,
	])

	ov.surface.pixels[0] = 0x11223344
	assert ov.content_hash([.highlight_hyperlinks]) != base

	wider := Overlay{
		cell_size: CellSize{
			width:  8
			height: 16
		}
		surface:   OverlaySurface{
			width:  5
			height: 2
			pixels: []u32{len: 10}
		}
	}
	assert wider.content_hash([.highlight_hyperlinks]) != base
}
