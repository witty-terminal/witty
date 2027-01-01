module font

import sync
import v.embed_file

$if !embedded_fonts_minimal ?&& !tinyc && (clang || gcc) && (linux || macos || freebsd) {
	#flag -DWITTY_FONT_RES_DIR=\"@VMODROOT/modules/font/res\"
	#include "@VMODROOT/modules/font/embedded_rodata.h"
}

fn C.witty_rodata_variable_ptr(out_len &u64) &u8
fn C.witty_rodata_variable_italic_ptr(out_len &u64) &u8
fn C.witty_rodata_symbols_ptr(out_len &u64) &u8
fn C.witty_rodata_emoji_ptr(out_len &u64) &u8
fn C.witty_rodata_emoji_text_ptr(out_len &u64) &u8

struct LazyEmbeddedSlot {
mut:
	asset embed_file.EmbedFileData
	bytes []u8
}

@[heap]
struct LazyEmbeddedAssets {
mut:
	lock            &sync.Mutex = sync.new_mutex()
	variable        LazyEmbeddedSlot
	variable_italic LazyEmbeddedSlot
	symbols         LazyEmbeddedSlot
	emoji           LazyEmbeddedSlot
	emoji_text      LazyEmbeddedSlot
}

fn init_lazy_embedded_assets() &LazyEmbeddedAssets {
	$if embedded_fonts_minimal ? {
		spleen := $embed_file('@VMODROOT/modules/font/res/spleen-8x16.otb')
		return &LazyEmbeddedAssets{
			variable:        LazyEmbeddedSlot{ asset: spleen }
			variable_italic: LazyEmbeddedSlot{ asset: spleen }
			symbols:         LazyEmbeddedSlot{ asset: spleen }
			emoji:           LazyEmbeddedSlot{ asset: spleen }
			emoji_text:      LazyEmbeddedSlot{ asset: spleen }
		}
	} $else {
		$if !tinyc && (clang || gcc) && (linux || macos || freebsd) {
			return &LazyEmbeddedAssets{}
		} $else {
			return &LazyEmbeddedAssets{
				variable:        LazyEmbeddedSlot{ asset: $embed_file('@VMODROOT/modules/font/res/JetBrainsMono-Variable.ttf') }
				variable_italic: LazyEmbeddedSlot{ asset: $embed_file('@VMODROOT/modules/font/res/JetBrainsMono-VariableItalic.ttf') }
				symbols:         LazyEmbeddedSlot{ asset: $embed_file('@VMODROOT/modules/font/res/SymbolsNerdFont-Regular.ttf') }
				emoji:           LazyEmbeddedSlot{ asset: $embed_file('@VMODROOT/modules/font/res/NotoColorEmoji.ttf') }
				emoji_text:      LazyEmbeddedSlot{ asset: $embed_file('@VMODROOT/modules/font/res/NotoEmoji-Regular.ttf') }
			}
		}
	}
}

const lazy_embedded_assets = init_lazy_embedded_assets()

fn lazy_embedded_bytes(slot &LazyEmbeddedSlot) []u8 {
	mut assets := unsafe { lazy_embedded_assets }
	assets.lock.lock()
	defer { assets.lock.unlock() }
	mut s := unsafe { &LazyEmbeddedSlot(slot) }
	if s.bytes.len == 0 {
		raw := s.asset.data()
		s.bytes = unsafe { raw.vbytes(s.asset.len) }
	}
	return s.bytes
}

fn rodata_font_bytes(ptr &u8, len u64) []u8 {
	assert ptr != unsafe { nil } && len > 0
	return unsafe { ptr.vbytes(int(len)) }
}

// embedded_variable_bytes returns the embedded variable regular font bytes
// from demand-paged read-only .rodata (zero _vinit copy/alloc on clang/gcc)
// or decompresses lazily on demand on fallback compilers.
pub fn embedded_variable_bytes() []u8 {
	$if !embedded_fonts_minimal ?&& !tinyc && (clang || gcc) && (linux || macos || freebsd) {
		mut len := u64(0)
		ptr := C.witty_rodata_variable_ptr(&len)
		return rodata_font_bytes(ptr, len)
	} $else {
		return lazy_embedded_bytes(&lazy_embedded_assets.variable)
	}
}

// embedded_variable_italic_bytes returns the embedded variable italic font bytes.
pub fn embedded_variable_italic_bytes() []u8 {
	$if !embedded_fonts_minimal ?&& !tinyc && (clang || gcc) && (linux || macos || freebsd) {
		mut len := u64(0)
		ptr := C.witty_rodata_variable_italic_ptr(&len)
		return rodata_font_bytes(ptr, len)
	} $else {
		return lazy_embedded_bytes(&lazy_embedded_assets.variable_italic)
	}
}

// embedded_symbols_nerd_font_bytes returns the embedded Nerd Font symbols bytes.
pub fn embedded_symbols_nerd_font_bytes() []u8 {
	$if !embedded_fonts_minimal ?&& !tinyc && (clang || gcc) && (linux || macos || freebsd) {
		mut len := u64(0)
		ptr := C.witty_rodata_symbols_ptr(&len)
		return rodata_font_bytes(ptr, len)
	} $else {
		return lazy_embedded_bytes(&lazy_embedded_assets.symbols)
	}
}

// embedded_emoji_bytes returns the embedded color emoji font bytes.
pub fn embedded_emoji_bytes() []u8 {
	$if !embedded_fonts_minimal ?&& !tinyc && (clang || gcc) && (linux || macos || freebsd) {
		mut len := u64(0)
		ptr := C.witty_rodata_emoji_ptr(&len)
		return rodata_font_bytes(ptr, len)
	} $else {
		return lazy_embedded_bytes(&lazy_embedded_assets.emoji)
	}
}

// embedded_emoji_text_bytes returns the embedded monochrome emoji font bytes.
pub fn embedded_emoji_text_bytes() []u8 {
	$if !embedded_fonts_minimal ?&& !tinyc && (clang || gcc) && (linux || macos || freebsd) {
		mut len := u64(0)
		ptr := C.witty_rodata_emoji_text_ptr(&len)
		return rodata_font_bytes(ptr, len)
	} $else {
		return lazy_embedded_bytes(&lazy_embedded_assets.emoji_text)
	}
}
