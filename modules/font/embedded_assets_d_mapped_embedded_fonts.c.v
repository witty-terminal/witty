module font

#include "@VMODROOT/modules/font/embedded_darwin.h"

fn C.witty_mapped_font_bytes(section &char, len &u64) &u8

pub fn embedded_variable_bytes() []u8 {
	return mapped_font_bytes(c'__font_mono')
}

pub fn embedded_variable_italic_bytes() []u8 {
	return mapped_font_bytes(c'__font_italic')
}

pub fn embedded_symbols_nerd_font_bytes() []u8 {
	return mapped_font_bytes(c'__font_symbols')
}

pub fn embedded_emoji_bytes() []u8 {
	return mapped_font_bytes(c'__font_emoji')
}

pub fn embedded_emoji_text_bytes() []u8 {
	return mapped_font_bytes(c'__font_emoji_tx')
}

fn mapped_font_bytes(section &char) []u8 {
	mut len := u64(0)
	bytes := C.witty_mapped_font_bytes(section, &len)
	assert bytes != unsafe { nil } && len > 0
	return unsafe { bytes.vbytes(int(len)) }
}
