module renderer

import math
import sync
import terminal

fn test_render_state_image_snapshot_generation_and_apply() ! {
	mut t := terminal.Terminal.init(terminal.Options{ cols: 20, rows: 6 })!
	t.width_px = 160
	t.height_px = 96
	defer { t.deinit() }
	mut state := RenderState{
		mutex:     sync.new_mutex()
		terminal_: &t
	}
	cell_size := CellSize{ width: 8, height: 16 }

	// Empty terminal with clean storage skips work.
	assert !state.snapshot_image_placements(cell_size)
	assert state.image_snapshot_generation() == 0

	// Insert an image and placement into terminal storage.
	img := terminal.Image{
		id:            1
		width:         8
		height:        16
		format:        .rgba
		data:          []u8{len: 8 * 16 * 4, init: 255}
		transmit_time: 100
	}
	mut storage := &t.screens.active.kitty_images
	storage.add_image(mut t.screens.active, img)!
	raw_pin := t.screens.active.pages.pin(terminal.Point.new(.active, terminal.Coordinate{
		x: 1
		y: 2
	})) or { return error('missing pin') }
	tracked_pin := t.screens.active.pages.track_pin(raw_pin)!
	storage.add_placement(mut t.screens.active, 1, 0, terminal.Placement{
		location: terminal.PlacementLocation(terminal.PlacementPin{
			pin: tracked_pin
		})
		z:        1
	})
	storage.dirty = true

	assert state.snapshot_image_placements(cell_size)
	gen1 := state.image_snapshot_generation()
	assert gen1 == 1
	assert state.image_snapshot.placements.len == 1

	mut irs := ImageRenderState.empty()
	defer { irs.deinit() }
	irs.apply_snapshot(&t, &state.image_snapshot)
	assert irs.snapshot_generation == gen1
	assert irs.kitty_placements.len == 1
	assert irs.kitty_placements[0].x == 1
	assert irs.kitty_placements[0].y == 2

	// Unchanged state and viewport must not bump generation.
	assert !state.snapshot_image_placements(cell_size)
	assert state.image_snapshot_generation() == gen1

	// Changing cell size bumps generation and refreshes snapshot.
	assert state.snapshot_image_placements(CellSize{ width: 10, height: 20 })
	assert state.image_snapshot_generation() == gen1 + 1

	// Explicit invalidation forces rebuild even when storage is clean.
	state.invalidate_images()
	assert state.image_snapshot_generation() > gen1 + 1
}

fn test_srgb_and_display_p3_premultiplication() {
	// sRGB transfer round-trip.
	for v in [f32(0.0), 0.02, 0.04045, 0.25, 0.5, 0.75, 1.0] {
		lin := srgb_to_linear_f32(v)
		rt := linear_to_srgb_f32(lin)
		assert math.abs(f64(rt - v)) < 0.0005
	}

	// Straight sRGB white at 50% alpha: linear premultiply yields ~128, gamma premultiply yields ~128.
	mut srgb_lin := [u8(255), 128, 0, 128]
	premultiply_rgba_srgb(mut srgb_lin, true)
	assert srgb_lin[0] == 128
	assert srgb_lin[1] < 64 // linear(0.5) * 0.5 ~= 0.107 -> 27
	assert srgb_lin[2] == 0
	assert srgb_lin[3] == 128

	mut srgb_gamma := [u8(200), 100, 50, 0]
	premultiply_rgba_srgb(mut srgb_gamma, false)
	assert srgb_gamma == [u8(0), 0, 0, 0]

	// Display-P3 conversion reduces pure sRGB red's R channel and adds small G/B spillover.
	mut dp3 := [u8(255), 0, 0, 255]
	premultiply_rgba_display_p3(mut dp3, false, true)
	assert dp3[0] > 200 && dp3[0] < 220
	assert dp3[1] > 5 && dp3[1] < 15
	assert dp3[2] > 0 && dp3[2] < 10
	assert dp3[3] == 255

	// Already Display-P3 at full alpha stays unchanged in non-linear mode.
	mut already_p3 := [u8(255), 0, 0, 255]
	premultiply_rgba_display_p3(mut already_p3, true, false)
	assert already_p3 == [u8(255), 0, 0, 255]

	// Already Display-P3 at half alpha premultiplies directly in non-linear mode.
	mut half_p3 := [u8(200), 100, 50, 128]
	premultiply_rgba_display_p3(mut half_p3, true, false)
	assert half_p3[0] == 100
	assert half_p3[1] == 50
	assert half_p3[2] == 25
	assert half_p3[3] == 128
}
