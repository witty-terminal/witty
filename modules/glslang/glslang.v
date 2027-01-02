module glslang

import sync
import sync.stdatomic

$if !system_glslang ? {
	#flag -I@VMODROOT/thirdparty/glslang
	#flag -I@VMODROOT/thirdparty/glslang/override
}
$if !managed_native ? {
	#flag @VMODROOT/.witty-build/native/libglslang.a
}

#flag darwin -lc++
#flag linux -lstdc++
#flag freebsd -lstdc++
#include "glslang/Include/glslang_c_interface.h"
#include "glslang/Public/resource_limits_c.h"

@[typedef]
pub struct C.glslang_input_t {
pub mut:
	language                          int
	stage                             int
	client                            int
	client_version                    int
	target_language                   int
	target_language_version           int
	code                              &char
	default_version                   int
	default_profile                   int
	force_default_version_and_profile int
	forward_compatible                int
	messages                          int
	resource                          voidptr
}

fn C.glslang_initialize_process() int
fn C.glslang_finalize_process()
pub fn C.glslang_default_resource() voidptr
pub fn C.glslang_shader_create(input &C.glslang_input_t) voidptr
pub fn C.glslang_shader_delete(shader voidptr)
pub fn C.glslang_shader_preprocess(shader voidptr, input &C.glslang_input_t) int
pub fn C.glslang_shader_parse(shader voidptr, input &C.glslang_input_t) int
pub fn C.glslang_shader_get_info_log(shader voidptr) &char
pub fn C.glslang_shader_get_info_debug_log(shader voidptr) &char
pub fn C.glslang_program_create() voidptr
pub fn C.glslang_program_delete(program voidptr)
pub fn C.glslang_program_add_shader(program voidptr, shader voidptr)
pub fn C.glslang_program_link(program voidptr, messages int) int
pub fn C.glslang_program_SPIRV_generate(program voidptr, stage int)
pub fn C.glslang_program_SPIRV_get_size(program voidptr) uint
pub fn C.glslang_program_SPIRV_get_ptr(program voidptr) &u32
pub fn C.glslang_program_get_info_log(program voidptr) &char
pub fn C.glslang_program_get_info_debug_log(program voidptr) &char

struct GlslangInitState {
mut:
	mu          sync.Mutex
	initialized i32
}

const glslang_init_state = &GlslangInitState{}

fn glslang_state_mut() &GlslangInitState {
	return unsafe { &GlslangInitState(glslang_init_state) }
}

pub fn is_initialized() bool {
	return stdatomic.load_i32(&glslang_init_state.initialized) != 0
}

// pkg/glslang/init.zig. Initialization is process setup, not a PATH tool.
// Guarded with an atomic fast-path and mutex so lazy callers across threads
// initialize glslang exactly once per active lifecycle.
pub fn initialize() ! {
	if stdatomic.load_i32(&glslang_init_state.initialized) != 0 {
		return
	}
	mut state := glslang_state_mut()
	state.mu.lock()
	defer {
		state.mu.unlock()
	}
	if stdatomic.load_i32(&state.initialized) != 0 {
		return
	}
	if C.glslang_initialize_process() == 0 {
		return error('GlslangInitFailed')
	}
	stdatomic.store_i32(&state.initialized, 1)
}

pub fn finalize() {
	mut state := glslang_state_mut()
	state.mu.lock()
	defer {
		state.mu.unlock()
	}
	if stdatomic.load_i32(&state.initialized) == 0 {
		return
	}
	C.glslang_finalize_process()
	stdatomic.store_i32(&state.initialized, 0)
}
