module simd

// Ghostty selects SIMD on native targets unless explicitly disabled.
// The C++ algorithms below are unchanged source from the reference commit.
pub const native_enabled = $if js {
	false
} $else $if wasm32 {
	false
} $else $if no_simd ? {
	false
} $else {
	true
}

$if !js && !wasm32 && !no_simd ? {
	#flag -I @VMODROOT/modules/simd/native
	#flag -I @VMODROOT/modules/simd/native/highway
	#flag -I @VMODROOT/modules/simd/native/simdutf
	#flag -I @VMODROOT/modules/simd/native/utfcpp/source
	$if !managed_native ? {
		#flag @VMODROOT/modules/simd/native/simd/base64.o
		#flag @VMODROOT/modules/simd/native/simd/index_of.o
		#flag @VMODROOT/modules/simd/native/simd/codepoint_width.o
		#flag @VMODROOT/modules/simd/native/simd/vt.o
		#flag @VMODROOT/modules/simd/native/simdutf/simdutf.o
		#flag @VMODROOT/modules/simd/native/abort.o
		#flag @VMODROOT/modules/simd/native/aligned_allocator.o
		#flag @VMODROOT/modules/simd/native/nanobenchmark.o
		#flag @VMODROOT/modules/simd/native/per_target.o
		#flag @VMODROOT/modules/simd/native/print.o
		#flag @VMODROOT/modules/simd/native/targets.o
		#flag @VMODROOT/modules/simd/native/timer.o
		#flag @VMODROOT/modules/simd/native/highway_bridge.o
	}
	// GCC notes that passing 64-byte AVX-512 vectors changed ABI in GCC 4.6.
	// Highway's per-target functions are internal, so the note is noise; it
	// also makes cc1plus report V's clang-only -Wno-incompatible-function-pointer-types.
	#flag linux -Wno-psabi
	#flag freebsd -Wno-psabi
	#flag darwin -lc++
	#flag linux -lstdc++
	#flag freebsd -lstdc++
	#include "witty_simd.h"
}

fn C.ghostty_simd_base64_max_length(&u8, uint) uint
fn C.ghostty_simd_base64_decode(&u8, uint, &u8) uint

@[noalloc]
fn C.ghostty_simd_index_of(u8, &u8, uint) uint

@[noalloc]
fn C.ghostty_simd_codepoint_width(u32) i8

fn C.ghostty_simd_decode_utf8_until_control_seq(&u8, uint, &u32, &uint) uint

@[noalloc]
fn C.witty_simd_scan_ascii_printable(&u8, uint) uint

@[noalloc]
fn C.witty_simd_scan_ascii_0x20_0x7f(&u8, uint) uint
