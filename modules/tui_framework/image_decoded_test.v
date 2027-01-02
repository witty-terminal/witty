module tui_framework

import encoding.base64
import image as vimage
import image.png as vpng
import os

fn nrgba_pixels(width int, height int, pix []u8) vimage.NRGBA {
	return vimage.NRGBA{
		pix:    pix
		stride: width * 4
		rect:   vimage.rect(0, 0, width, height)
	}
}

fn test_decoded_image_source_conversion_and_transmission() {
	mut vx := Vaxis.new(VaxisOptions{})
	defer { vx.screen.deinit(); vx.screen_last.deinit() }
	image := nrgba_pixels(2, 1, [u8(10), 20, 30, 40, 50, 60, 70, 80])
	vx.transmit_image(image, .rgb) or { assert err.msg() == 'NoGraphicsCapability' }
	assert vx.next_img_id == 1
	vx.caps.kitty_graphics = true
	rgb := vx.transmit_image(image, .rgb)!
	// RGB has no alpha channel: pixels are composited onto black.
	assert rgb.sequence == '\x1b_Gf=24,s=2,v=1,i=1;${base64.encode([u8(1), 3, 4, 15, 18, 22])}\x1b\\'
	rgba := vx.transmit_image(image, .rgba)!
	assert rgba.sequence == '\x1b_Gf=32,s=2,v=1,i=2;${base64.encode(image.pix)}\x1b\\'
	png := vx.transmit_image(image, .png)!
	assert png.sequence == '\x1b_Gf=100,s=2,v=1,i=3;${base64.encode(vpng.encode_to_bytes(image)!)}\x1b\\'
	assert png.image.width == 2 && png.image.height == 1
	assert vx.next_img_id == 4
}

fn test_transmit_image_uses_bounds_with_a_nonzero_origin() {
	mut vx := Vaxis.new(VaxisOptions{})
	defer { vx.screen.deinit(); vx.screen_last.deinit() }
	vx.caps.kitty_graphics = true
	base := nrgba_pixels(2, 1, [u8(1), 2, 3, 255, 4, 5, 6, 255])
	second := base.sub_image(vimage.rect(1, 0, 2, 1))
	sent := vx.transmit_image(second, .rgb)!
	assert sent.image.width == 1 && sent.image.height == 1
	assert sent.sequence.contains(';${base64.encode([u8(4), 5, 6])}\x1b\\')
}

fn test_load_image_path_and_memory_sources_decode_and_transmit_png() {
	mut vx := Vaxis.new(VaxisOptions{})
	defer { vx.screen.deinit(); vx.screen_last.deinit() }
	vx.load_image(ImageSourcePath{ path: '/missing/should-not-be-opened' }) or {
		assert err.msg() == 'NoGraphicsCapability'
	}
	vx.caps.kitty_graphics = true
	image := nrgba_pixels(8, 1, []u8{len: 32, init: u8(index * 7)})
	encoded := vpng.encode_to_bytes(image)!
	expected := '\x1b_Gf=100,s=8,v=1,i=1;${base64.encode(encoded)}\x1b\\'
	memory := vx.load_image(ImageSourceMemory{bytes: encoded})!
	assert memory.image.width == 8 && memory.image.height == 1
	assert memory.sequence == expected
	path := os.join_path(os.temp_dir(), 'witty-vaxis-image-${os.getpid()}.png')
	os.write_file_array(path, encoded)!
	defer { os.rm(path) or {} }
	file := vx.load_image(ImageSourcePath{path: path})!
	assert file.image.width == 8 && file.image.height == 1
	assert file.sequence == expected.replace('i=1;', 'i=2;')
	vx.load_image(ImageSourceMemory{bytes: [u8(1), 2, 3]}) or { return }
	assert false, 'undecodable bytes must fail'
}
