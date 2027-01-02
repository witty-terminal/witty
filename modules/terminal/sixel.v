module terminal

import math
import security

pub const sixel_max_palette_size = 256
pub const sixel_default_max_raw_bytes = uint(16 * 1024 * 1024)

// SixelImage holds a decoded, bounds-checked RGBA framebuffer from a DCS q stream.
pub struct SixelImage {
pub:
	width      u32
	height     u32
	data       []u8
	aspect_num u32 = 1
	aspect_den u32 = 1
}

enum SixelParseState as u8 {
	ground
	repeat
	color
	raster
}

// SixelDecoder is a bounded, byte-by-byte streaming decoder for DEC Sixel (DCS q).
pub struct SixelDecoder {
mut:
	state          SixelParseState = .ground
	params         []u32
	cur_param      u32
	has_param      bool
	raw_bytes      uint
	max_raw_bytes  uint = sixel_default_max_raw_bytes
	bg_transparent bool
	aspect_num     u32 = 1
	aspect_den     u32 = 1
	raster_w       u32
	raster_h       u32
	has_raster     bool

	palette    [sixel_max_palette_size]u32 // Packed RGBA (r | g<<8 | b<<16 | a<<24)
	color_idx  u32
	cursor_x   u32
	cursor_y   u32
	max_x      u32
	max_y      u32
	repeat_cnt u32

	buf_w   u32
	buf_h   u32
	pixels  []u32 // Row-major packed RGBA, 0 means untouched (transparent/bg filled on finish)
	written []bool
}

fn pack_rgba(r u8, g u8, b u8, a u8) u32 {
	return u32(r) | (u32(g) << 8) | (u32(b) << 16) | (u32(a) << 24)
}

fn default_sixel_palette() [sixel_max_palette_size]u32 {
	mut p := [sixel_max_palette_size]u32{}
	// Standard VT340 16-color default palette.
	vt_colors := [
		[u8(0), 0, 0], // 0: black
		[u8(51), 51, 204], // 1: blue
		[u8(204), 33, 33], // 2: red
		[u8(51), 204, 51], // 3: green
		[u8(204), 51, 204], // 4: magenta
		[u8(51), 204, 204], // 5: cyan
		[u8(204), 204, 51], // 6: yellow
		[u8(135), 135, 135], // 7: gray 50%
		[u8(66), 66, 66], // 8: gray 25%
		[u8(84), 84, 153], // 9: light blue
		[u8(153), 66, 66], // 10: light red
		[u8(84), 153, 84], // 11: light green
		[u8(153), 84, 153], // 12: light magenta
		[u8(84), 153, 153], // 13: light cyan
		[u8(153), 153, 84], // 14: light yellow
		[u8(204), 204, 204], // 15: gray 75%
	]
	for i, c in vt_colors {
		p[i] = pack_rgba(c[0], c[1], c[2], 255)
	}
	for i in vt_colors.len .. sixel_max_palette_size {
		p[i] = pack_rgba(255, 255, 255, 255)
	}
	return p
}

// sixel_hls_to_rgb converts VT340 HLS (hue 0..360 where 0=blue, 120=red,
// 240=green; lightness 0..100; saturation 0..100) into 8-bit RGB.
pub fn sixel_hls_to_rgb(h_deg u32, l_pct u32, s_pct u32) (u8, u8, u8) {
	l := f64(if l_pct > 100 { u32(100) } else { l_pct }) / 100.0
	s := f64(if s_pct > 100 { u32(100) } else { s_pct }) / 100.0
	if s == 0.0 {
		v := u8(math.round(l * 255.0))
		return v, v, v
	}
	// VT340 defines 0=blue, 120=red, 240=green -> shift by 240 deg to standard HSL.
	h := f64((h_deg + 240) % 360) / 360.0
	q := if l < 0.5 { l * (1.0 + s) } else { l + s - l * s }
	p := 2.0 * l - q
	r := sixel_hue_to_rgb(p, q, h + 1.0 / 3.0)
	g := sixel_hue_to_rgb(p, q, h)
	b := sixel_hue_to_rgb(p, q, h - 1.0 / 3.0)
	return u8(math.round(r * 255.0)), u8(math.round(g * 255.0)), u8(math.round(b * 255.0))
}

fn sixel_hue_to_rgb(p f64, q f64, t_in f64) f64 {
	mut t := t_in
	if t < 0.0 {
		t += 1.0
	}
	if t > 1.0 {
		t -= 1.0
	}
	if t < 1.0 / 6.0 {
		return p + (q - p) * 6.0 * t
	}
	if t < 1.0 / 2.0 {
		return q
	}
	if t < 2.0 / 3.0 {
		return p + (q - p) * (2.0 / 3.0 - t) * 6.0
	}
	return p
}

// SixelDecoder.init creates a bounded Sixel decoder for DCS P1;P2;P3 q.
pub fn SixelDecoder.init(p1 u16, p2 u16, p3 u16) !SixelDecoder {
	_ = p1
	_ = p3
	return SixelDecoder{
		bg_transparent: p2 == 1
		palette:        default_sixel_palette()
	}
}

fn (mut self SixelDecoder) reset_params() {
	self.params.clear()
	self.cur_param = 0
	self.has_param = false
}

fn (mut self SixelDecoder) push_digit(d u8) {
	v := u64(self.cur_param) * 10 + u64(d - `0`)
	self.cur_param = if v > 0xFFFF_FFFF { u32(0xFFFF_FFFF) } else { u32(v) }
	self.has_param = true
}

fn (mut self SixelDecoder) commit_param() {
	if self.has_param || self.params.len > 0 {
		self.params << self.cur_param
	}
	self.cur_param = 0
	self.has_param = false
}

fn (mut self SixelDecoder) flush_state() ! {
	match self.state {
		.color {
			if self.has_param {
				self.commit_param()
			}
			self.apply_color()
		}
		.raster {
			if self.has_param {
				self.commit_param()
			}
			self.apply_raster()!
		}
		.repeat {
			// Truncated repeat sequence with no data byte: ignore safely.
			self.repeat_cnt = 0
		}
		.ground {}
	}
	self.reset_params()
	self.state = .ground
}

fn (mut self SixelDecoder) apply_color() {
	if self.params.len == 0 {
		return
	}
	idx := self.params[0] % u32(sixel_max_palette_size)
	self.color_idx = idx
	if self.params.len >= 5 {
		cs := self.params[1]
		p1 := self.params[2]
		p2 := self.params[3]
		p3 := self.params[4]
		if cs == 1 {
			r, g, b := sixel_hls_to_rgb(p1 % 360, p2, p3)
			self.palette[idx] = pack_rgba(r, g, b, 255)
		} else if cs == 2 {
			r := u8(math.round(f64(if p1 > 100 { u32(100) } else { p1 }) * 255.0 / 100.0))
			g := u8(math.round(f64(if p2 > 100 { u32(100) } else { p2 }) * 255.0 / 100.0))
			b := u8(math.round(f64(if p3 > 100 { u32(100) } else { p3 }) * 255.0 / 100.0))
			self.palette[idx] = pack_rgba(r, g, b, 255)
		}
	}
}

fn (mut self SixelDecoder) apply_raster() ! {
	if self.params.len >= 2 {
		if self.params[0] > 0 {
			self.aspect_num = self.params[0]
		}
		if self.params[1] > 0 {
			self.aspect_den = self.params[1]
		}
	}
	if self.params.len >= 4 {
		ph := self.params[2]
		pv := self.params[3]
		if ph > 0 && pv > 0 {
			security.validate_sixel_dimensions(ph, pv, self.raw_bytes)!
			self.raster_w = ph
			self.raster_h = pv
			self.has_raster = true
			self.ensure_capacity(ph, pv)!
		}
	}
}

fn (mut self SixelDecoder) ensure_capacity(req_w u32, req_h u32) ! {
	if req_w == 0 || req_h == 0 {
		return
	}
	if req_w > security.max_sixel_width || req_h > security.max_sixel_height {
		return error('Sixel dimensions exceed ${security.max_sixel_width}x${security.max_sixel_height}')
	}
	if req_w <= self.buf_w && req_h <= self.buf_h {
		return
	}
	mut new_w := if self.buf_w == 0 { u32(64) } else { self.buf_w }
	mut new_h := if self.buf_h == 0 { u32(64) } else { self.buf_h }
	for new_w < req_w {
		new_w = if new_w * 2 > security.max_sixel_width { security.max_sixel_width } else { new_w * 2 }
	}
	for new_h < req_h {
		new_h = if new_h * 2 > security.max_sixel_height { security.max_sixel_height } else { new_h * 2 }
	}
	pixels_count := u64(new_w) * u64(new_h)
	if pixels_count > u64(security.max_sixel_bytes) / 4 {
		return error('Sixel framebuffer exceeds ${security.max_sixel_bytes} bytes')
	}
	mut new_pixels := []u32{len: int(pixels_count)}
	mut new_written := []bool{len: int(pixels_count)}
	if self.buf_w > 0 && self.buf_h > 0 {
		for y in 0 .. self.buf_h {
			src_off := int(y * self.buf_w)
			dst_off := int(y * new_w)
			copy(mut new_pixels[dst_off..dst_off + int(self.buf_w)],
				self.pixels[src_off..src_off + int(self.buf_w)])
			copy(mut new_written[dst_off..dst_off + int(self.buf_w)],
				self.written[src_off..src_off + int(self.buf_w)])
		}
	}
	self.buf_w = new_w
	self.buf_h = new_h
	self.pixels = new_pixels
	self.written = new_written
}

fn (mut self SixelDecoder) draw_sixel_column(bits u8, repeat_in u32) ! {
	count := if repeat_in == 0 { u32(1) } else { repeat_in }
	if count > security.max_sixel_width {
		return error('Sixel repeat count ${count} exceeds ${security.max_sixel_width}')
	}
	end_x := u64(self.cursor_x) + u64(count)
	if end_x > u64(security.max_sixel_width) {
		return error('Sixel width ${end_x} exceeds ${security.max_sixel_width}')
	}
	end_y := u64(self.cursor_y) + 6
	if end_y > u64(security.max_sixel_height) {
		return error('Sixel height ${end_y} exceeds ${security.max_sixel_height}')
	}
	if bits != 0 {
		self.ensure_capacity(u32(end_x), u32(end_y))!
		color := self.palette[self.color_idx]
		mut highest_row := self.max_y
		for bit in u32(0) .. u32(6) {
			if (bits & (u8(1) << bit)) == 0 {
				continue
			}
			y := self.cursor_y + bit
			if y + 1 > highest_row {
				highest_row = y + 1
			}
			row_base := int(y * self.buf_w)
			for dx in u32(0) .. count {
				idx := row_base + int(self.cursor_x + dx)
				self.pixels[idx] = color
				self.written[idx] = true
			}
		}
		self.max_y = highest_row
	}
	self.cursor_x = u32(end_x)
	if self.cursor_x > self.max_x {
		self.max_x = self.cursor_x
	}
}

// put feeds a single DCS payload byte into the streaming Sixel decoder.
pub fn (mut self SixelDecoder) put(b u8) ! {
	self.raw_bytes++
	if self.raw_bytes > self.max_raw_bytes {
		return error('Sixel stream exceeded maximum byte limit ${self.max_raw_bytes}')
	}

	if self.state in [.color, .raster, .repeat] {
		if b >= `0` && b <= `9` {
			self.push_digit(b)
			return
		}
		if b == `;` && self.state in [.color, .raster] {
			self.commit_param()
			return
		}
		if self.state == .repeat {
			count := if self.has_param { self.cur_param } else { u32(1) }
			self.reset_params()
			self.state = .ground
			if b >= `?` && b <= `~` {
				self.draw_sixel_column(b - `?`, count)!
				return
			}
			// Non-sixel byte after !Pn cancels repeat and is processed normally.
		} else {
			self.flush_state()!
		}
	}

	match b {
		`#` {
			self.reset_params()
			self.state = .color
		}
		`"` {
			self.reset_params()
			self.state = .raster
		}
		`!` {
			self.reset_params()
			self.state = .repeat
		}
		`$` {
			self.cursor_x = 0
		}
		`-` {
			next_y := u64(self.cursor_y) + 6
			if next_y > u64(security.max_sixel_height) {
				return error('Sixel height ${next_y} exceeds ${security.max_sixel_height}')
			}
			self.cursor_x = 0
			self.cursor_y = u32(next_y)
		}
		`?`...`~` {
			self.draw_sixel_column(b - `?`, 1)!
		}
		else {
			// Ignore whitespace and unrecognized control/padding bytes per VT340.
		}
	}
}

// finish finalizes decoding and returns the bounds-checked RGBA SixelImage.
pub fn (mut self SixelDecoder) finish() !SixelImage {
	self.flush_state()!
	width := if self.has_raster && self.raster_w > self.max_x { self.raster_w } else { self.max_x }
	height := if self.has_raster && self.raster_h > self.max_y { self.raster_h } else { self.max_y }
	security.validate_sixel_dimensions(width, height, self.raw_bytes)!

	total_bytes := int(u64(width) * u64(height) * 4)
	mut out := []u8{len: total_bytes}
	bg := if self.bg_transparent { u32(0) } else { self.palette[0] }
	bg_r := u8(bg & 0xFF)
	bg_g := u8((bg >> 8) & 0xFF)
	bg_b := u8((bg >> 16) & 0xFF)
	bg_a := u8((bg >> 24) & 0xFF)

	for y in u32(0) .. height {
		for x in u32(0) .. width {
			dst := int((u64(y) * u64(width) + u64(x)) * 4)
			if x < self.buf_w && y < self.buf_h {
				idx := int(y * self.buf_w + x)
				if self.written[idx] {
					px := self.pixels[idx]
					out[dst] = u8(px & 0xFF)
					out[dst + 1] = u8((px >> 8) & 0xFF)
					out[dst + 2] = u8((px >> 16) & 0xFF)
					out[dst + 3] = u8((px >> 24) & 0xFF)
					continue
				}
			}
			out[dst] = bg_r
			out[dst + 1] = bg_g
			out[dst + 2] = bg_b
			out[dst + 3] = bg_a
		}
	}

	return SixelImage{
		width:      width
		height:     height
		data:       out
		aspect_num: self.aspect_num
		aspect_den: self.aspect_den
	}
}
