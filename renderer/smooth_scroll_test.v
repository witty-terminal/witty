module renderer

import math

fn test_smooth_scroll_projection_matrix_offset() {
	mut r := Renderer{}
	r.cells.resize(GridSize{ columns: 9, rows: 4 })!
	r.set_screen_size(Size{
		screen:  ScreenSize{
			width:  100
			height: 80
		}
		cell:    CellSize{
			width:  10
			height: 16
		}
		padding: Padding{
			top:    4
			bottom: 4
			left:   5
			right:  5
		}
	})
	base_ty := r.uniforms.projection_matrix[13]
	assert r.smooth_scroll_y_offset() == 0.0

	// Shifting offset_y by +8px shifts vp_top/vp_bottom by +8px (moves row 0 UP by 8px).
	r.smooth_scroll_offset_y = 8.0
	r.update_screen_size_uniforms()
	shifted_ty := r.uniforms.projection_matrix[13]
	assert shifted_ty > base_ty
	assert math.abs(r.smooth_scroll_y_offset() - 8.0) < 0.001

	// Restoring zero offset reproduces exact baseline projection matrix.
	r.smooth_scroll_offset_y = 0.0
	r.update_screen_size_uniforms()
	assert r.uniforms.projection_matrix[13] == base_ty
}
