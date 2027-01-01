module sw_wayland

import apprt
import configpkg
import core
import font
import input
import os
import renderer
import sync
import terminal

$if linux && !vinix ? {
	#include <signal.h>

	fn C.raise(sig int) int
	fn C.witty_wl_layer_version_supported(version u32) bool
}

fn test_sw_wayland_startup_gating() {
	old_wl := os.getenv_opt('WAYLAND_DISPLAY')
	defer {
		if value := old_wl {
			os.setenv('WAYLAND_DISPLAY', value, true)
		} else {
			os.unsetenv('WAYLAND_DISPLAY')
		}
	}
	os.unsetenv('WAYLAND_DISPLAY')
	assert !is_supported()

	os.setenv('WAYLAND_DISPLAY', '  ', true)
	assert !is_supported()

	os.setenv('WAYLAND_DISPLAY', 'wayland-1', true)
	$if linux && !vinix ? {
		assert is_supported()
	} $else {
		assert !is_supported()
	}
}

fn test_opaque_region_dims_and_sigusr2_reload_flag() {
	$if linux && !vinix ? {
		mut out_w := i32(-1)
		mut out_h := i32(-1)
		assert C.witty_wl_opaque_region_dims(true, 1024, 768, &out_w, &out_h)
		assert out_w == 1024
		assert out_h == 768

		assert C.witty_wl_opaque_region_dims(true, 0, -5, &out_w, &out_h)
		assert out_w == max_i32
		assert out_h == max_i32

		assert !C.witty_wl_opaque_region_dims(false, 1024, 768, &out_w, &out_h)
		assert out_w == 0
		assert out_h == 0

		assert C.witty_wl_sigusr2_install(unsafe { nil })
		defer {
			C.witty_wl_sigusr2_uninstall()
		}
		assert !C.witty_wl_sigusr2_take_pending()
		assert C.raise(C.SIGUSR2) == 0
		assert C.witty_wl_sigusr2_take_pending()
		assert !C.witty_wl_sigusr2_take_pending()
	}
}

fn test_window_metadata_helpers() {
	mut cfg := configpkg.Config.default()
	assert default_window_class().starts_with('com.witty_terminal.witty')
	assert effective_window_app_id(&cfg) == default_window_class()
	cfg.class = 'custom.witty.app'
	assert effective_window_app_id(&cfg) == 'custom.witty.app'

	assert effective_window_title(&cfg) == 'Witty'
	cfg.title = 'Custom Title'
	assert effective_window_title(&cfg) == 'Custom Title'

	assert effective_window_opaque(&cfg)
	cfg.background_opacity = 0.85
	assert !effective_window_opaque(&cfg)
}

fn test_xkb_evdev_and_cursor_mappings() {
	$if linux && !vinix ? {
		assert translate_xkb_keysym(0x0061) == .key_a
		assert translate_xkb_keysym(0x0041) == .key_a
		assert translate_xkb_keysym(0x0037) == .digit_7
		assert translate_xkb_keysym(0xff0d) == .enter
		assert translate_xkb_keysym(0xff09) == .tab
		assert translate_xkb_keysym(0xff1b) == .escape
		assert translate_xkb_keysym(0xff52) == .arrow_up
		assert translate_xkb_keysym(0xffc2) == .f5
		assert translate_xkb_keysym(0xffe3) == .control_left
		assert translate_xkb_keysym(0x002b) == .equal
		assert translate_xkb_keysym(0x003d) == .equal
		assert translate_xkb_keysym(0x002d) == .minus
		assert translate_xkb_keysym(0x0030) == .digit_0

		assert translate_evdev_button(0x110) == input.MouseButton.left
		assert translate_evdev_button(0x111) == input.MouseButton.right
		assert translate_evdev_button(0x112) == input.MouseButton.middle
		assert translate_evdev_button(0x113) == input.MouseButton.four

		assert map_cursor_shape(.text) == u32(C.WITTY_WL_CURSOR_TEXT)
		assert map_cursor_shape(.pointer) == u32(C.WITTY_WL_CURSOR_POINTER)
		assert map_cursor_shape(.ew_resize) == u32(C.WITTY_WL_CURSOR_EW_RESIZE)
		assert map_cursor_shape(.not_allowed) == u32(C.WITTY_WL_CURSOR_NOT_ALLOWED)
	}
}

fn test_shm_dirty_band_double_buffer_sync() ! {
	$if linux && !vinix ? {
		w := u32(16)
		h := u32(8)
		slot_bytes := u64(w) * u64(h) * 4
		fd := C.witty_wl_create_shm_fd(slot_bytes * 2)
		assert fd >= 0
		defer {
			C.witty_wl_close_fd(fd)
		}

		map_ptr := C.witty_wl_shm_mmap(fd, slot_bytes * 2)
		assert map_ptr != unsafe { nil }
		defer {
			C.witty_wl_shm_munmap(map_ptr, slot_bytes * 2)
		}

		slot0 := unsafe { &u32(map_ptr) }
		slot1 := unsafe { &u32(&u8(map_ptr) + slot_bytes) }

		bg := u32(0xff282c34)
		mut canvas := []u32{len: int(w * h), init: bg}
		mut rects := [8]C.WittyWlRect{}

		// Frame 1: full sync into slot0.
		n1 := C.witty_wl_sync_shm_dirty(canvas.data, slot0, w, h, true, &rects[0], 8)
		assert n1 == 1
		assert rects[0].x == 0 && rects[0].y == 0
		assert rects[0].width == i32(w) && rects[0].height == i32(h)

		// Unchanged sync emits 0 damage rects.
		n0 := C.witty_wl_sync_shm_dirty(canvas.data, slot0, w, h, false, &rects[0], 8)
		assert n0 == 0

		// Frame 2: full sync into slot1, then draw cursor/glyph change on rows 3..4 in canvas.
		_ = C.witty_wl_sync_shm_dirty(canvas.data, slot1, w, h, true, &rects[0], 8)
		canvas[3 * int(w) + 5] = u32(0xffeeddcc)
		canvas[4 * int(w) + 7] = u32(0xffeeddcc)
		// Sync incremental to slot1: only rows 3..4, cols 5..7 differ.
		n2 := C.witty_wl_sync_shm_dirty(canvas.data, slot1, w, h, false, &rects[0], 8)
		assert n2 == 1
		assert rects[0].x == 5 && rects[0].y == 3
		assert rects[0].width == 3 && rects[0].height == 2

		// Frame 3: change col 2 on row 6 and swap back to slot0 (which is still at Frame 1!).
		// Dirty scanner against slot0 must report BOTH band (3..4) and band (6..6).
		canvas[6 * int(w) + 2] = u32(0xff112233)
		n3 := C.witty_wl_sync_shm_dirty(canvas.data, slot0, w, h, false, &rects[0], 8)
		assert n3 == 2
		assert rects[0].x == 5 && rects[0].y == 3 && rects[0].width == 3 && rects[0].height == 2
		assert rects[1].x == 2 && rects[1].y == 6 && rects[1].width == 1 && rects[1].height == 1

		// Verify ARGB8888 -> RGBA8 byte conversion parity.
		mut rgba := [4]u8{}
		C.witty_wl_bgra_to_rgba(canvas.data, unsafe { &rgba[0] }, 1)
		assert rgba == [u8(0x28), 0x2c, 0x34, 0xff]!
	}
}

fn test_shm_double_buffered_a_b_a_and_a_b_c_damage() ! {
	$if linux && !vinix ? {
		w := u32(16)
		h := u32(8)
		slot_bytes := u64(w) * u64(h) * 4
		fd := C.witty_wl_create_shm_fd(slot_bytes * 2)
		assert fd >= 0
		defer {
			C.witty_wl_close_fd(fd)
		}

		map_ptr := C.witty_wl_shm_mmap(fd, slot_bytes * 2)
		assert map_ptr != unsafe { nil }
		defer {
			C.witty_wl_shm_munmap(map_ptr, slot_bytes * 2)
		}

		slot0 := unsafe { &u32(map_ptr) }
		slot1 := unsafe { &u32(&u8(map_ptr) + slot_bytes) }
		bg := u32(0xff282c34)
		mut frame_a := []u32{len: int(w * h), init: bg}
		mut frame_b := frame_a.clone()
		frame_b[3 * int(w) + 5] = u32(0xffeeddcc)
		frame_b[4 * int(w) + 7] = u32(0xffeeddcc)
		mut frame_c := frame_a.clone()
		frame_c[6 * int(w) + 2] = u32(0xff112233)

		mut rects := [8]C.WittyWlRect{}

		// Frame 1 (A -> slot0, no front buffer yet): full damage + full copy.
		n1 := C.witty_wl_sync_shm_double_buffered(frame_a.data, slot0, unsafe { &u32(nil) },
			w, h, true, &rects[0], 8)
		assert n1 == 1
		assert rects[0].x == 0 && rects[0].y == 0
		assert rects[0].width == i32(w) && rects[0].height == i32(h)

		// Frame 2 (B -> slot1, front = slot0(A), slot1 needs_full_sync=true):
		// must emit ONLY B-vs-A damage while fully syncing slot1.
		n2 := C.witty_wl_sync_shm_double_buffered(frame_b.data, slot1, slot0, w, h, true,
			&rects[0], 8)
		assert n2 == 1
		assert rects[0].x == 5 && rects[0].y == 3
		assert rects[0].width == 3 && rects[0].height == 2

		// Frame 3 (A -> slot0, front = slot1(B), slot0 already holds A!):
		// A->B->A MUST NOT return 0; must emit B->A damage so compositor swaps & repaints.
		n3 := C.witty_wl_sync_shm_double_buffered(frame_a.data, slot0, slot1, w, h, false,
			&rects[0], 8)
		assert n3 == 1
		assert rects[0].x == 5 && rects[0].y == 3
		assert rects[0].width == 3 && rects[0].height == 2

		// Frame 4 (A -> slot1 again, identical to front = slot0(A)): must return 0.
		n4 := C.witty_wl_sync_shm_double_buffered(frame_a.data, slot1, slot0, w, h, false,
			&rects[0], 8)
		assert n4 == 0

		// Frame 5: present B into slot1 (front = slot0(A)), then C into slot0 (front = slot1(B)).
		// slot0 still had A, and C reverts rows 3..4 from B back to A while changing row 6 col 2.
		// Damage against front(B) MUST include BOTH (5,3,3,2) AND (2,6,1,1).
		_ = C.witty_wl_sync_shm_double_buffered(frame_b.data, slot1, slot0, w, h, false,
			&rects[0], 8)
		n5 := C.witty_wl_sync_shm_double_buffered(frame_c.data, slot0, slot1, w, h, false,
			&rects[0], 8)
		assert n5 == 2
		assert rects[0].x == 5 && rects[0].y == 3 && rects[0].width == 3 && rects[0].height == 2
		assert rects[1].x == 2 && rects[1].y == 6 && rects[1].width == 1 && rects[1].height == 1
		// Verify slot0 backing memory now matches frame_c completely.
		unsafe {
			assert C.memcmp(slot0, frame_c.data, slot_bytes) == 0
		}
	}
}

fn test_software_canvas_renders_and_links_without_gl() ! {
	$if linux && !vinix ? {
		mut library := font.Library.init()!
		defer {
			library.deinit()
		}
		mut collection := font.Collection.init()
		collection.load_options = font.LoadOptions{
			library: library
			size:    font.DesiredSize{
				points: 12
				xdpi:   96
				ydpi:   96
			}
		}
		load_opts := collection.load_options or { return error('missing font load options') }
		collection.add(font.Face.init_mem(library, font.embedded_regular, load_opts.face_options())!,
			font.AddOptions{
				style:           .regular
				fallback:        false
				size_adjustment: .none_
			})!
		mut grid := font.SharedGrid.init(font.CodepointResolver{
			collection: collection
		})!
		defer {
			grid.deinit()
		}

		mut term := terminal.Terminal.init(terminal.Options{ cols: 16, rows: 3 })!
		defer {
			term.deinit()
		}
		term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 40, g: 44, b: 52 })
		term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{ r: 220, g: 224, b: 232 })
		mut stream := term.vt_stream()
		defer {
			stream.deinit()
		}
		stream.next_slice('\x1b[?25lwl_shm ok'.bytes())!

		mut state := renderer.RenderState{
			mutex:     sync.new_mutex()
			terminal_: &term
		}
		defer {
			state.mutex.destroy()
		}

		mut cfg := configpkg.Config.default_config()
		w := u32(grid.metrics.cell_width) * 16
		h := u32(grid.metrics.cell_height) * 3
		mut r := renderer.Renderer.init_software_headless(renderer.RendererOpts{
			config:    renderer.DerivedConfig.init(&cfg)!
			size:      renderer.Size{
				screen: renderer.ScreenSize{ width: w, height: h }
				cell:   renderer.CellSize{
					width:  grid.metrics.cell_width
					height: grid.metrics.cell_height
				}
			}
			font_grid: &grid
		})!
		defer {
			r.deinit()
		}
		r.update_frame(&state, false)!

		mut canvas := []u32{len: int(w * h)}
		assert r.draw_software_frame(canvas.data, w, h, true)
		// BGRA8888 (0xff282c34) written directly for WL_SHM_FORMAT_XRGB8888/ARGB8888.
		assert canvas[0] == u32(0xff282c34)

		// Verify sw_wayland itself never links libwayland-egl (note: tests that
		// import core pull ui via core/surface.v:1467 until core decouples ui).
		if ldd_exe := os.find_abs_path_of_executable('ldd') {
			mut proc := os.new_process(ldd_exe)
			proc.set_args([os.executable()])
			proc.set_redirect_stdio()
			proc.run()
			out := proc.stdout_slurp()
			proc.wait()
			code := proc.code
			proc.close()
			if code == 0 {
				assert !out.contains('libwayland-egl.so')
			}
		}

		// Verify sw_wayland.c standalone binary links ONLY libwayland-client/libc/libdl
		// with ZERO libGL, libEGL, libwayland-egl, or libX11 dependencies.
		cc := os.find_abs_path_of_executable('clang') or {
			os.find_abs_path_of_executable('gcc') or { return }
		}
		ldd_exe := os.find_abs_path_of_executable('ldd') or { return }
		smoke_c := os.join_path(os.temp_dir(), 'witty_sw_wl_ldd_${os.getpid()}.c')
		smoke_bin := os.join_path(os.temp_dir(), 'witty_sw_wl_ldd_${os.getpid()}')
		defer {
			os.rm(smoke_c) or {}
			os.rm(smoke_bin) or {}
		}
		os.write_file(smoke_c, '#include "sw_wayland.h"\nint main(void) { uint32_t s[4] = {1,2,3,4}, d[4] = {0}; WittyWlRect r[2]; return witty_wl_sync_shm_dirty(s, d, 2, 2, true, r, 2) == 1 ? 0 : 1; }\n')!
		sw_dir := os.dir(@FILE)
		mut cproc := os.new_process(cc)
		cproc.set_args(['-O2', '-Wall', '-Wextra', '-Werror', '-I', sw_dir, smoke_c,
			os.join_path(sw_dir, 'sw_wayland.c'), '-lwayland-client', '-ldl', '-o', smoke_bin])
		cproc.set_redirect_stdio()
		cproc.run()
		_ = cproc.stderr_slurp()
		cproc.wait()
		c_ok := cproc.code == 0
		cproc.close()
		assert c_ok

		mut lproc := os.new_process(ldd_exe)
		lproc.set_args([smoke_bin])
		lproc.set_redirect_stdio()
		lproc.run()
		ldd_out := lproc.stdout_slurp()
		lproc.wait()
		l_ok := lproc.code == 0
		lproc.close()
		assert l_ok
		assert ldd_out.contains('libwayland-client.so')
		assert !ldd_out.contains('libGL.so')
		assert !ldd_out.contains('libEGL.so')
		assert !ldd_out.contains('libwayland-egl.so')
		assert !ldd_out.contains('libX11.so')
	}
}

fn test_optional_live_cage_wayland_shm_smoke() ! {
	$if linux && !vinix ? {
		cage := os.find_abs_path_of_executable('cage') or {
			eprintln('skip live cage wl_shm smoke: cage not in PATH')
			return
		}
		if os.getenv('WITTY_TEST_CAGE_SW_WAYLAND') != '1' {
			eprintln('skip live cage wl_shm smoke (set WITTY_TEST_CAGE_SW_WAYLAND=1; cage=${cage})')
			return
		}
		cc := os.find_abs_path_of_executable('clang') or {
			os.find_abs_path_of_executable('gcc') or { return }
		}
		smoke_c := os.join_path(os.temp_dir(), 'witty_sw_wl_cage_${os.getpid()}.c')
		smoke_bin := os.join_path(os.temp_dir(), 'witty_sw_wl_cage_${os.getpid()}')
		defer {
			os.rm(smoke_c) or {}
			os.rm(smoke_bin) or {}
		}
		os.write_file(smoke_c, '#include <stdlib.h>
#include "sw_wayland.h"
typedef struct { int configured; int32_t w; int32_t h; int frame_done; } St;
static void on_cfg(void *ud, int32_t w, int32_t h, bool a, bool f, bool m) {
	(void)a; (void)f; (void)m;
	St *s = (St *)ud; s->configured = 1; s->w = w; s->h = h;
}
static void on_done(void *ud) { ((St *)ud)->frame_done++; }
int main(void) {
	St st = {0};
	WittyWlCallbacks cbs = {0};
	cbs.user_data = &st;
	cbs.on_configure = on_cfg;
	cbs.on_frame_done = on_done;
	char err[256] = {0};
	void *w = witty_wl_init("com.witty.test", "Witty wl_shm cage", 320, 200, false, true, true, &cbs, err, sizeof(err));
	if (!w) return 2;
	uint32_t pw = st.w > 0 ? (uint32_t)st.w : 320u;
	uint32_t ph = st.h > 0 ? (uint32_t)st.h : 200u;
	uint32_t *fb = (uint32_t *)malloc((size_t)pw * ph * 4);
	for (uint32_t i = 0; i < pw * ph; ++i) fb[i] = 0xff282c34u;
	if (witty_wl_present_bgra(w, fb, pw, ph, (int32_t)pw, (int32_t)ph, true) < 0) return 3;
	for (int k = 0; k < 20 && st.frame_done == 0; ++k) {
		if (witty_wl_poll_step(w, 50) < 0) break;
	}
	fb[0] = 0xffaabbccu;
	if (witty_wl_present_bgra(w, fb, pw, ph, (int32_t)pw, (int32_t)ph, true) < 0) return 4;
	free(fb);
	witty_wl_deinit(w);
	return st.configured ? 0 : 5;
}
')!
		sw_dir := os.dir(@FILE)
		mut cproc := os.new_process(cc)
		cproc.set_args(['-O2', '-Wall', '-Wextra', '-Werror', '-I', sw_dir, smoke_c,
			os.join_path(sw_dir, 'sw_wayland.c'), '-lwayland-client', '-ldl', '-o', smoke_bin])
		cproc.set_redirect_stdio()
		cproc.run()
		_ = cproc.stderr_slurp()
		cproc.wait()
		c_ok := cproc.code == 0
		cproc.close()
		assert c_ok

		mut rproc := os.new_process(cage)
		rproc.set_args(['-s', '--', smoke_bin])
		mut env_map := os.environ()
		env_map['WLR_BACKENDS'] = 'headless'
		env_map['WLR_LIBINPUT_NO_DEVICES'] = '1'
		env_map['XDG_RUNTIME_DIR'] = os.temp_dir()
		env_map.delete('WAYLAND_DISPLAY')
		env_map.delete('DISPLAY')
		rproc.set_environment(env_map)
		rproc.set_redirect_stdio()
		rproc.run()
		_ = rproc.stdout_slurp()
		_ = rproc.stderr_slurp()
		rproc.wait()
		exit_code := rproc.code
		rproc.close()
		assert exit_code == 0
	}
}

fn test_quick_terminal_geometry_uses_logical_output_size() ! {
	$if linux && !vinix ? {
		mut size := configpkg.QuickTerminalSize{}
		size.parse_cli('50%,75%')!
		for pos in [configpkg.QuickTerminalPosition.top, .bottom, .left, .right, .center] {
			anchor, width, height := sw_layer_geometry(pos, size, 1600, 900)
			match pos {
				.top, .bottom {
					assert anchor == if pos == .top { 1 } else { 2 }
					assert width == 1200 && height == 450
				}
				.left, .right {
					assert anchor == if pos == .left { 4 } else { 8 }
					assert width == 800 && height == 675
				}
				.center {
					assert anchor == 0
					assert width == 800 && height == 675
				}
			}
		}
		size.parse_cli('400px')!
		_, w, h := sw_layer_geometry(.top, size, 480, 300)
		assert w == 480 && h == 300
	}
}

fn test_quick_terminal_rejects_exclusive_only_compositors() {
	$if linux && !vinix ? {
		for version in 1 .. 4 {
			assert !C.witty_wl_layer_version_supported(u32(version))
		}
		assert C.witty_wl_layer_version_supported(4)
		assert C.witty_wl_layer_version_supported(5)
	}
}

fn test_quick_terminal_autohide_requires_a_focus_transition() {
	$if linux && !vinix ? {
		mut app := &SwWaylandApp{
			core:    &core.App{}
			runtime: &apprt.RuntimeApp{}
		}
		app.runtime.config.quick_terminal_autohide = true
		mut w := &SwWindow{ app: app, quick: true, focused: false }
		app.windows << w
		sw_on_configure(w, 1280, 720, false, false, false)
		assert !w.hide_pending
		sw_on_configure(w, 1280, 400, true, false, false)
		assert w.focused
		sw_on_configure(w, 1280, 400, false, false, false)
		assert w.hide_pending
		app.reap_closed_windows()
		assert app.windows.len == 1 && !w.hide_pending && !w.layer_sized
		app.runtime.config.quick_terminal_autohide = false
		sw_on_configure(w, 1280, 720, true, false, false)
		sw_on_configure(w, 1280, 400, false, false, false)
		assert !w.hide_pending
		sw_on_close(w)
		assert w.hide_pending && !w.closed
		mut regular := &SwWindow{ app: app }
		sw_on_close(regular)
		assert regular.closed
	}
}

// Set WITTY_TEST_LAYER_SHELL=1 only on a test compositor with layer-shell v4.
fn test_optional_live_layer_shell_maps_and_remaps() ! {
	$if linux && !vinix ? {
		if os.getenv('WITTY_TEST_LAYER_SHELL') != '1' && os.getenv('WITTY_TEST_WAYLAND_LAYER') != '1' {
			return
		}
		mut err_buf := [256]char{}
		disp := C.witty_wl_display_init(&err_buf[0], 256)
		assert disp != unsafe { nil }
		defer {
			C.witty_wl_display_deinit(disp)
		}
		assert C.witty_wl_display_has_layer_shell(disp)
		mut app := &SwWaylandApp{
			core:    &core.App{}
			runtime: &apprt.RuntimeApp{}
			disp:    disp
		}
		app.quick_only = true
		app.server_mode = true
		class_name := 'witty.quick-test-${os.getpid()}'
		app.start_ipc_listener(class_name)!
		defer { app.stop_ipc_listener() }
		app.runtime.config.quick_terminal_size.parse_cli('50%')!
		mut w := &SwWindow{ app: app, quick: true, focused: false }
		app.windows << w
		cbs := w.callbacks()
		for keyboard_mode in [u32(0), 2] {
			w.wl_win = C.witty_wl_layer_create(disp, keyboard_mode, true, &cbs, &err_buf[0], 256)
			assert w.wl_win != unsafe { nil }
			mut pixels := &u32(unsafe { nil })
			mut full := true
			assert C.witty_wl_shm_acquire(w.wl_win, 1, 1, true, &pixels, &full) < 0
			for _ in 0 .. 30 {
				if w.layer_sized { break }
				assert C.witty_wl_display_poll_step(disp, 50) >= 0
			}
			assert w.layer_sized
			pw, ph := w.pixel_size()
			slot := C.witty_wl_shm_acquire(w.wl_win, pw, ph, true, &pixels, &full)
			assert slot >= 0
			unsafe { C.memset(pixels, 0, uint(pw) * ph * 4) }
			assert C.witty_wl_shm_commit(w.wl_win, slot, w.logical_w, w.logical_h, true,
				unsafe { nil }, 0) == 0
			for _ in 0 .. 30 {
				if !C.witty_wl_frame_pending(w.wl_win) { break }
				assert C.witty_wl_display_poll_step(disp, 50) >= 0
			}
			assert !C.witty_wl_frame_pending(w.wl_win)
			if keyboard_mode == 0 {
				// No local key event or focused window is needed to dismiss via IPC.
				assert !w.focused
				assert apprt.try_client_toggle_quick_terminal(class_name)!
				for _ in 0 .. 50 {
					rc := C.witty_wl_display_poll_step(disp, 50)
					assert rc >= 0
					if (rc & C.WITTY_WL_POLL_IPC) != 0 {
						app.accept_pending_ipc()
						break
					}
				}
			} else {
				sw_on_close(w)
			}
			assert w.hide_pending
			app.reap_closed_windows()
			assert C.witty_wl_display_window_count(disp) == 0
			assert !w.closed && isnil(w.wl_win)
		}
	}
}
