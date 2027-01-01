module renderer

$if !wasm32 && !renderer_webgl ? {
	#include "@VMODROOT/modules/renderer/window_raster.h"
	#include "@VMODROOT/modules/renderer/window_raster_mt.h"
	$if linux || macos {
		#flag -pthread
	}

	@[typedef]
	struct C.witty_raster_glyph_run {
		data  voidptr
		count uint
	}

	@[typedef]
	struct C.witty_raster_frame {
		pixels           voidptr
		bg_cells         voidptr
		grayscale        voidptr
		color            voidptr
		dirty_rows       voidptr
		dirty_spans      voidptr
		dirty_rows_count uint
		bg_count         uint
		stride           uint
		width            i32
		height           i32
		cell_width       i32
		cell_height      i32
		columns          i32
		rows             i32
		glyph_x          i32
		glyph_y          i32
		background_x     i32
		background_y     i32
		grayscale_size   u32
		color_size       u32
		padding_extend   u32
		minimum_contrast f32
		cursor_col       u16
		cursor_row       u16
		background       [4]u8
		cursor           [4]u8
		display_p3       bool
		cursor_wide      bool
		srgb_output      bool
	}

	fn C.witty_window_raster_background(frame &C.witty_raster_frame)
	fn C.witty_window_raster_glyphs(frame &C.witty_raster_frame, data voidptr, count uint)
	fn C.witty_window_raster_frame_mt(frame &C.witty_raster_frame, runs &C.witty_raster_glyph_run, run_count uint, dirty_rows int, requested_workers int) int
	fn C.witty_window_raster_bgra_to_rgba(bgra &u32, rgba &u8, pixel_count uint)
}
