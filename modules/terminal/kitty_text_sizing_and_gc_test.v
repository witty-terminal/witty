module terminal

import compress.zlib
import osc

fn test_kitty_predecode_limits_reject_oversized_and_zlib_bombs() ! {
	// Declared uncompressed size exceeds total_limit before any allocation or decode.
	if _ := validate_predecode_limits(100, 100, .rgba, 16, 1024) {
		assert false, 'expected pre-decode ENOSPC rejection for oversized dimensions'
	} else {
		assert err.msg().contains('ENOSPC')
	}

	// Compressed payload smaller than limit that expands past storage_limit fails with ENOSPC.
	big := []u8{len: 8192, init: 65}
	compressed := zlib.compress(big)!
	assert compressed.len < 1024

	cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				image_id:    1
				width:       64
				height:      32
				format_:     .rgba
				compression: .zlib_deflate
				medium:      .direct
			}
		})
		data:    compressed
	}
	if mut loading := LoadingImage.init_from_cmd_with_limit(&cmd, 1024) {
		defer { loading.deinit() }
		assert false, 'expected declared RGBA size to fail pre-decode check'
	} else {
		assert err.msg().contains('ENOSPC')
	}

	// PNG/headerless payload expanding past storage_limit during zlib inflate fails with ENOSPC.
	png_cmd := Command{
		control: Control(ControlTransmit{
			transmission: Transmission{
				image_id:    2
				format_:     .png
				compression: .zlib_deflate
				medium:      .direct
			}
		})
		data:    compressed
	}
	mut loading_png := LoadingImage.init_from_cmd_with_limit(&png_cmd, 1024)!
	defer { loading_png.deinit() }
	if _ := loading_png.complete() {
		assert false, 'expected zlib bomb expansion to fail with ENOSPC'
	} else {
		assert err.msg().contains('ENOSPC')
	}
}

fn test_kitty_anonymous_image_gc_on_ed3_and_scroll_off() ! {
	mut t := Terminal.init(Options{ cols: 20, rows: 4 })!
	defer { t.deinit() }
	mut screen := t.screens.active
	mut storage := &screen.kitty_images

	// Explicit image ID 10 and anonymous (implicit_id) image ID 11.
	explicit_img := Image{
		id:            10
		implicit_id:   false
		width:         2
		height:        2
		format:        .rgba
		data:          []u8{len: 16, init: 255}
		transmit_time: 1
	}
	anon_img := Image{
		id:            11
		implicit_id:   true
		width:         2
		height:        2
		format:        .rgba
		data:          []u8{len: 16, init: 128}
		transmit_time: 2
	}
	storage.add_image(mut screen, explicit_img)!
	storage.add_image(mut screen, anon_img)!

	raw_pin := screen.pages.pin(Point.new(.active, Coordinate{ x: 0, y: 0 })) or {
		return error('missing pin')
	}
	mut tracked := screen.pages.track_pin(raw_pin)!
	// Simulate pin becoming garbage (scrolled out of history).
	tracked.garbage = true
	storage.add_placement(mut screen, 11, 0, Placement{
		location: PlacementLocation(PlacementPin{ pin: tracked })
	})

	// Explicit image remains; anonymous image is reclaimed when its placement is reaped.
	storage.reap_placements(mut screen, false)
	assert storage.image_by_id(11) == none
	assert storage.image_by_id(10) != none

	// Anonymous image with no placements is reclaimed on ED3 (erase_history).
	anon_img2 := Image{
		id:            12
		implicit_id:   true
		width:         2
		height:        2
		format:        .rgba
		data:          []u8{len: 16, init: 64}
		transmit_time: 3
	}
	storage.add_image(mut screen, anon_img2)!
	assert storage.image_by_id(12) != none
	screen.erase_history()
	assert storage.image_by_id(12) == none
	assert storage.image_by_id(10) != none
}

fn test_osc66_kitty_text_sizing_end_to_end() ! {
	mut t := Terminal.init(Options{ cols: 30, rows: 6 })!
	defer { t.deinit() }
	mut s := Stream.init_alloc[ReadonlyHandler](voidptr(1), ReadonlyHandler.init(mut t))
	defer { s.deinit() }

	s.next_slice('\x1b]66;s=2:w=3:n=1:d=2:v=1:h=2;Hi\x07'.bytes())!
	span := t.screens.active.text_sizing_at(0, 0) or {
		assert false, 'expected OSC 66 text sizing metadata at (0, 0)'
		return
	}
	assert span.scale == 2
	assert span.width == 3
	assert span.numerator == 1
	assert span.denominator == 2
	assert span.valign == osc.KittyTextSizingVAlign.bottom
	assert span.halign == osc.KittyTextSizingHAlign.center
	assert span.text == 'Hi'
	assert span.cols_used == 6
	assert span.rows_used == 2
	assert t.screens.active.cursor.x == 6

	t.screens.active.reset()
	assert t.screens.active.text_sizing_at(0, 0) == none
}
