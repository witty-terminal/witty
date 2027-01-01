module renderer

$if !vinix ?&& !renderer_software ?&& (renderer_opengl ?|| (!renderer_metal ?&& !macos && !ios)) {
	import configpkg
	import dl
	import encoding.binary
	import font
	import opengl
	import os
	import sync
	import terminal

	$if linux {
		type ShaderCacheEglGetProcAddr = fn (&char) voidptr
		type ShaderCacheEglGetPlatformDisplay = fn (u32, voidptr, voidptr) voidptr
		type ShaderCacheEglInit = fn (voidptr, &i32, &i32) u32
		type ShaderCacheEglBindAPI = fn (u32) u32
		type ShaderCacheEglChooseConfig = fn (voidptr, &i32, &voidptr, i32, &i32) u32
		type ShaderCacheEglCreateContext = fn (voidptr, voidptr, voidptr, &i32) voidptr
		type ShaderCacheEglMakeCurrent = fn (voidptr, voidptr, voidptr, voidptr) u32
		type ShaderCacheEglDestroyContext = fn (voidptr, voidptr) u32
		type ShaderCacheEglTerminate = fn (voidptr) u32
	}

	fn test_gl_shader_cache_dir_honors_env_and_no_cache() {
		old_no_cache := os.getenv_opt('NO_CACHE')
		old_gl_cache := os.getenv_opt('WITTY_GL_SHADER_CACHE')
		old_xdg := os.getenv_opt('XDG_CACHE_HOME')
		defer {
			if v := old_no_cache {
				os.setenv('NO_CACHE', v, true)
			} else {
				os.unsetenv('NO_CACHE')
			}
			if v := old_gl_cache {
				os.setenv('WITTY_GL_SHADER_CACHE', v, true)
			} else {
				os.unsetenv('WITTY_GL_SHADER_CACHE')
			}
			if v := old_xdg {
				os.setenv('XDG_CACHE_HOME', v, true)
			} else {
				os.unsetenv('XDG_CACHE_HOME')
			}
		}

		os.unsetenv('NO_CACHE')
		os.unsetenv('WITTY_GL_SHADER_CACHE')
		custom_xdg := os.join_path(os.temp_dir(), 'witty-gl-cache-env-test')
		os.setenv('XDG_CACHE_HOME', custom_xdg, true)
		assert gl_shader_cache_dir() or { '' } == os.join_path(custom_xdg, 'witty', 'shaders')

		os.setenv('NO_CACHE', '1', true)
		assert gl_shader_cache_dir() == none

		os.setenv('NO_CACHE', '0', true)
		assert gl_shader_cache_dir() or { '' } == os.join_path(custom_xdg, 'witty', 'shaders')

		os.setenv('WITTY_GL_SHADER_CACHE', '0', true)
		assert gl_shader_cache_dir() == none
	}

	fn test_gl_shader_cache_key_and_binary_codec_validation() ! {
		k1 := gl_shader_cache_key('Mesa', 'llvmpipe', '4.5', .gl43, 'v1', 'f1')
		k2 := gl_shader_cache_key('Mesa', 'llvmpipe', '4.5', .gl43, 'v1', 'f1')
		assert k1 == k2
		assert k1.len == 64
		assert k1 != gl_shader_cache_key('NVIDIA', 'llvmpipe', '4.5', .gl43, 'v1', 'f1')
		assert k1 != gl_shader_cache_key('Mesa', 'Iris', '4.5', .gl43, 'v1', 'f1')
		assert k1 != gl_shader_cache_key('Mesa', 'llvmpipe', '4.6', .gl43, 'v1', 'f1')
		assert k1 != gl_shader_cache_key('Mesa', 'llvmpipe', '4.5', .gl33, 'v1', 'f1')
		assert k1 != gl_shader_cache_key('Mesa', 'llvmpipe', '4.5', .gl43, 'v2', 'f1')
		assert k1 != gl_shader_cache_key('Mesa', 'llvmpipe', '4.5', .gl43, 'v1', 'f2')

		payload := [u8(0xde), 0xad, 0xbe, 0xef, 0x01, 0x02]
		encoded := encode_gl_program_binary_cache(0x925f, payload)!
		assert encoded.len == gl_shader_cache_header_len + payload.len
		fmt, decoded := decode_gl_program_binary_cache(encoded)!
		assert fmt == u32(0x925f)
		assert decoded == payload

		// Corrupt magic
		mut bad_magic := encoded.clone()
		bad_magic[0] = u8(`X`)
		if _, _ := decode_gl_program_binary_cache(bad_magic) {
			assert false, 'expected bad magic rejection'
		}

		// Corrupt payload byte (SHA-256 mismatch)
		mut bad_sum := encoded.clone()
		bad_sum[gl_shader_cache_header_len + 2] ^= 0xff
		if _, _ := decode_gl_program_binary_cache(bad_sum) {
			assert false, 'expected checksum mismatch rejection'
		}

		// Truncated / trailing bytes / out-of-range declared length
		if _, _ := decode_gl_program_binary_cache(encoded[..encoded.len - 1]) {
			assert false, 'expected truncated payload rejection'
		}
		mut trailing := encoded.clone()
		trailing << u8(0)
		if _, _ := decode_gl_program_binary_cache(trailing) {
			assert false, 'expected trailing byte rejection'
		}
		mut huge_len := encoded.clone()
		binary.little_endian_put_u32(mut huge_len[12..16], u32(gl_shader_cache_max_bytes + 1))
		if _, _ := decode_gl_program_binary_cache(huge_len) {
			assert false, 'expected oversized length rejection'
		}
		if _ := encode_gl_program_binary_cache(1, []) {
			assert false, 'expected empty payload encode error'
		}
	}

	fn test_lazy_opengl_shaders_swapchain_slot_and_program_binary_cache_egl() ! {
		$if linux {
			egl := dl.open('libEGL.so.1', dl.rtld_lazy)
			if egl == unsafe { nil } {
				return
			}
			defer { dl.close(egl) }

			p_get_proc_addr := dl.sym(egl, 'eglGetProcAddress')
			p_init := dl.sym(egl, 'eglInitialize')
			p_bind_api := dl.sym(egl, 'eglBindAPI')
			p_choose_cfg := dl.sym(egl, 'eglChooseConfig')
			p_create_ctx := dl.sym(egl, 'eglCreateContext')
			p_make_cur := dl.sym(egl, 'eglMakeCurrent')
			p_destroy_ctx := dl.sym(egl, 'eglDestroyContext')
			p_term := dl.sym(egl, 'eglTerminate')
			if p_get_proc_addr == unsafe { nil } || p_init == unsafe { nil }
				|| p_bind_api == unsafe { nil } || p_choose_cfg == unsafe { nil }
				|| p_create_ctx == unsafe { nil } || p_make_cur == unsafe { nil }
				|| p_destroy_ctx == unsafe { nil } || p_term == unsafe { nil } {
				return
			}

			egl_get_proc := ShaderCacheEglGetProcAddr(p_get_proc_addr)
			p_get_plat := egl_get_proc(c'eglGetPlatformDisplayEXT')
			if p_get_plat == unsafe { nil } {
				return
			}
			dpy := ShaderCacheEglGetPlatformDisplay(p_get_plat)(u32(0x31dd), unsafe { nil },
				unsafe { nil })
			if dpy == unsafe { nil } {
				return
			}
			defer {
				_ = ShaderCacheEglTerminate(p_term)(dpy)
			}
			mut maj := i32(0)
			mut min_ := i32(0)
			if ShaderCacheEglInit(p_init)(dpy, &maj, &min_) == 0 {
				return
			}
			if ShaderCacheEglBindAPI(p_bind_api)(u32(0x30a2)) == 0 {
				return
			}
			cfg_attrs := [i32(0x3040), 0x0008, 0x3024, 8, 0x3023, 8, 0x3022, 8, 0x3038]!
			mut cfg := unsafe { nil }
			mut num_cfg := i32(0)
			if ShaderCacheEglChooseConfig(p_choose_cfg)(dpy, &cfg_attrs[0], &cfg, 1,
				&num_cfg) == 0 || num_cfg < 1 {
				return
			}
			ctx_attrs := [i32(0x3098), 3, 0x30fb, 3, 0x30fd, 1, 0x3038]!
			ctx := ShaderCacheEglCreateContext(p_create_ctx)(dpy, cfg, unsafe { nil },
				&ctx_attrs[0])
			if ctx == unsafe { nil } {
				return
			}
			defer {
				_ = ShaderCacheEglDestroyContext(p_destroy_ctx)(dpy, ctx)
			}
			if ShaderCacheEglMakeCurrent(p_make_cur)(dpy, unsafe { nil }, unsafe { nil }, ctx) == 0 {
				return
			}
			defer {
				_ = ShaderCacheEglMakeCurrent(p_make_cur)(dpy, unsafe { nil }, unsafe { nil },
					unsafe { nil })
			}

			old_renderer := os.getenv_opt('WITTY_RENDERER')
			old_xdg := os.getenv_opt('XDG_CACHE_HOME')
			old_no_cache := os.getenv_opt('NO_CACHE')
			old_gl_cache := os.getenv_opt('WITTY_GL_SHADER_CACHE')
			os.unsetenv('WITTY_RENDERER')
			os.unsetenv('NO_CACHE')
			os.unsetenv('WITTY_GL_SHADER_CACHE')
			tmp_cache := os.join_path(os.temp_dir(), 'witty-gl-prog-cache-${os.getpid()}')
			os.rmdir_all(tmp_cache) or {}
			os.setenv('XDG_CACHE_HOME', tmp_cache, true)
			defer {
				os.rmdir_all(tmp_cache) or {}
				if prev := old_renderer {
					os.setenv('WITTY_RENDERER', prev, true)
				} else {
					os.unsetenv('WITTY_RENDERER')
				}
				if prev := old_xdg {
					os.setenv('XDG_CACHE_HOME', prev, true)
				} else {
					os.unsetenv('XDG_CACHE_HOME')
				}
				if prev := old_no_cache {
					os.setenv('NO_CACHE', prev, true)
				} else {
					os.unsetenv('NO_CACHE')
				}
				if prev := old_gl_cache {
					os.setenv('WITTY_GL_SHADER_CACHE', prev, true)
				} else {
					os.unsetenv('WITTY_GL_SHADER_CACHE')
				}
			}

			_ = negotiate_opengl_context(p_get_proc_addr) or { return }
			defer {
				opengl.unload()
			}

			// Verify lazy shader init compiles only Frame-1 core pipelines.
			mut library := font.Library.init()!
			defer { library.deinit() }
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
			defer { grid.deinit() }

			mut term := terminal.Terminal.init(terminal.Options{ cols: 8, rows: 2 })!
			defer { term.deinit() }
			term.colors.background = terminal.DynamicRGB.init(terminal.RGB{ r: 40, g: 44, b: 52 })
			term.colors.foreground = terminal.DynamicRGB.init(terminal.RGB{
				r: 220
				g: 224
				b: 232
			})
			state := RenderState{
				mutex:     sync.new_mutex()
				terminal_: &term
			}
			defer { state.mutex.destroy() }

			mut cfg_witty := configpkg.Config.default_config()
			derived1 := DerivedConfig.init(&cfg_witty)!
			mut r1 := Renderer.init(RendererOpts{
				config:    derived1
				font_grid: &grid
				size:      Size{
					screen: ScreenSize{ width: 64, height: 24 }
					cell:   CellSize{ width: 8, height: 12 }
				}
			})!
			defer { r1.deinit() }
			assert !r1.is_software()
			assert r1.shaders.bg_color.program != 0
			assert r1.shaders.cell_bg.program != 0
			assert r1.shaders.cell_text.program != 0
			assert r1.shaders.image.program == 0
			assert r1.shaders.bg_image.program == 0
			assert r1.frames.len == opengl_swap_chain_count
			assert r1.frames[0].target.fbo == 0
			assert r1.frames[1].target.fbo != 0

			r1.api.texture_output = true
			opengl.viewport(0, 0, 64, 24)!
			r1.update_frame(&state, false)!
			r1.draw_frame(true)!
			// Frame 1 text-only draw keeps image/bg_image uncompiled and slot 0 lazy.
			assert r1.shaders.image.program == 0
			assert r1.shaders.bg_image.program == 0
			assert r1.frames[0].target.fbo == 0
			shot1 := r1.screenshot_frame()!
			assert shot1.rgba[3] == 255

			// Frame 2 initializes slot 0 lazily on demand.
			r1.mark_dirty()
			r1.update_frame(&state, false)!
			r1.draw_frame(true)!
			assert r1.frames[0].target.fbo != 0

			// Trigger overlay image draw -> compiles image shader lazily; bg_image stays unused.
			mut ov := Overlay.init(r1.size)!
			defer { ov.deinit() }
			r1.images.overlay_update(ov)
			r1.mark_dirty()
			r1.update_frame(&state, false)!
			r1.draw_frame(true)!
			assert r1.shaders.image.program != 0
			assert r1.shaders.bg_image.program == 0

			// Check disk program binary cache if supported by the active EGL driver.
			if _ := GLProgramBinaryApi.load() {
				shader_dir := gl_shader_cache_dir() or { return error('expected shader cache dir') }
				files := os.ls(shader_dir) or { []string{} }
				mut bin_files := []string{}
				for name in files {
					if name.ends_with('.bin') {
						bin_files << os.join_path(shader_dir, name)
					}
				}
				assert bin_files.len >= 4

				// Corrupt one cached .bin and verify Renderer 2 recovers cleanly and heals it.
				corrupt_target := bin_files[0]
				os.write_bytes(corrupt_target, [u8(0), 1, 2, 3])!

				derived2 := DerivedConfig.init(&cfg_witty)!
				mut r2 := Renderer.init(RendererOpts{
					config:    derived2
					font_grid: &grid
					size:      Size{
						screen: ScreenSize{ width: 64, height: 24 }
						cell:   CellSize{ width: 8, height: 12 }
					}
				})!
				defer { r2.deinit() }
				assert r2.shaders.bg_color.program != 0
				assert r2.shaders.cell_bg.program != 0
				assert r2.shaders.cell_text.program != 0
				healed := os.read_bytes(corrupt_target)!
				_, payload2 := decode_gl_program_binary_cache(healed)!
				assert payload2.len > 0

				r2.api.texture_output = true
				r2.update_frame(&state, false)!
				r2.draw_frame(true)!
				shot2 := r2.screenshot_frame()!
				assert shot2.rgba[3] == 255
			}
		}
	}
}
