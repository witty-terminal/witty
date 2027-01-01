module ui_runtime

import apprt
import configpkg
import core
import os
import ui

fn test_early_wakeup_is_noop_before_ready() {
	prev_app := g_app
	defer {
		g_app = prev_app
	}

	// Null g_app must return cleanly without touching ui.
	g_app = unsafe { nil }
	wakeup(unsafe { nil })

	mut rt_app := &apprt.RuntimeApp{
		config: configpkg.Config.default_config()
	}
	mut app := &App{
		core:    &core.App{}
		runtime: rt_app
		ready:   false
	}
	g_app = app
	$if !vinix ?&& !ui_headless ?&& (linux || ui_custom_rendering ?) {
		before := ui.render_stats().requests
		wakeup(unsafe { nil })
		after := ui.render_stats().requests
		assert after == before

		app.ready = true
		wakeup(unsafe { nil })
		assert ui.render_stats().requests == before + 1

		// .render is already drained inside on_frame()'s build_screen() before
		// render_pane() and present(), so it must not queue a duplicate frame.
		after_wakeup := ui.render_stats().requests
		assert !should_refresh_after_app_action(.render)
		assert should_refresh_after_app_action(.toggle_command_palette)
		assert dispatch_action(voidptr(app), apprt.RuntimeAction{
			target: apprt.Target(apprt.AppTarget{})
			action: .render
			data:   apprt.ActionVoid{}
		}) or { false }
		assert ui.render_stats().requests == after_wakeup
	} $else {
		wakeup(unsafe { nil })
	}
}

fn test_precreate_initial_pane_and_abort_cleanup_leaves_zero_grids() ! {
	$if !vinix ? {
		prev_app := g_app
		defer {
			g_app = prev_app
		}

		mut cfg := configpkg.Config.default_config()
		cfg.command = configpkg.Command(configpkg.DirectCmd{
			direct: ['/bin/sh', '-c', 'exit 0']
		})
		cfg.window_width = 80
		cfg.window_height = 24

		mut core_app := core.App.create()!
		defer {
			core_app.destroy()
		}
		mut rt_app := &apprt.RuntimeApp{
			config:    cfg
			wakeup_fn: wakeup
		}
		mut app := &App{
			core:    core_app
			runtime: rt_app
			ready:   false
		}
		rt_app.user_data = app
		g_app = app

		app.precreate_initial_pane()!
		assert !isnil(app.preinit_pane)
		assert app.preinit_pane.surface.has_preinit()
		win_size := app.preinit_pane.surface.preinit_window_size() or {
			assert false, 'expected preinit_window_size when window dimensions are set'
			apprt.InitialSize{}
		}
		assert win_size.width > 0 && win_size.height > 0
		assert core_app.font_grid_set.count() == 1
		assert core_app.surfaces.len == 0

		// Aborting before window_ready must tear down IO/PTY and release the grid cleanly.
		app.cleanup_preinit_pane()
		assert isnil(app.preinit_pane)
		assert core_app.font_grid_set.count() == 0
		assert core_app.surfaces.len == 0
	}
}

fn test_attach_initial_tab_syncs_geometry_and_completes_renderer() ! {
	$if (linux || windows) && !vinix ? {
		prev_app := g_app
		prev_renderer := os.getenv('WITTY_RENDERER')
		os.setenv('WITTY_RENDERER', 'software', true)
		defer {
			if prev_renderer.len == 0 {
				os.unsetenv('WITTY_RENDERER')
			} else {
				os.setenv('WITTY_RENDERER', prev_renderer, true)
			}
			g_app = prev_app
		}

		mut cfg := configpkg.Config.default_config()
		cfg.command = configpkg.Command(configpkg.DirectCmd{
			direct: ['/bin/sh', '-c', 'sleep 0.2']
		})

		mut core_app := core.App.create()!
		defer {
			core_app.destroy()
		}
		mut rt_app := &apprt.RuntimeApp{
			config:          cfg
			actions_handled: true
			wakeup_fn:       wakeup
		}
		mut app := &App{
			core:    core_app
			runtime: rt_app
			ready:   false
		}
		rt_app.user_data = app
		g_app = app

		app.precreate_initial_pane()!
		assert !isnil(app.preinit_pane)

		app.ready = true
		app.attach_initial_tab()!
		defer {
			for mut tab in app.tabs {
				mut iterator := tab.tree.iterator()
				for {
					entry := iterator.next() or { break }
					mut pane := unsafe { entry.view }
					app.destroy_pane(mut pane)
				}
				tab.tree.free()
			}
			app.tabs.clear()
		}

		assert isnil(app.preinit_pane)
		assert app.tabs.len == 1
		assert core_app.surfaces.len == 1
		pane := app.active_pane() or {
			assert false, 'expected active pane after attach_initial_tab'
			return
		}
		assert !pane.surface.has_preinit()
		expected_size := size_in_pixels(ui.bounds(), initial_window_scale())
		assert pane.host.size == expected_size
		assert pane.surface.size.screen.width == expected_size.width
		assert pane.surface.size.screen.height == expected_size.height
		assert pane.surface.renderer.is_software()
	}
}

fn test_precreate_initial_pane_error_after_partial_init_has_no_double_free() ! {
	$if !vinix ? {
		prev_app := g_app
		defer {
			g_app = prev_app
		}

		mut cfg := configpkg.Config.default_config()
		// Non-positive font size fails deterministically inside init_io_with_options
		// across all platforms without triggering a second Surface.deinit() from
		// precreate_initial_pane().
		cfg.font_size = -1.0

		mut core_app := core.App.create()!
		defer {
			core_app.destroy()
		}
		mut rt_app := &apprt.RuntimeApp{
			config:    cfg
			wakeup_fn: wakeup
		}
		mut app := &App{
			core:    core_app
			runtime: rt_app
			ready:   false
		}
		rt_app.user_data = app
		g_app = app
		defer {
			app.cleanup_preinit_pane()
		}

		mut failed := false
		app.precreate_initial_pane() or { failed = true }
		assert failed
		assert isnil(app.preinit_pane)
		assert isnil(app.initializing)
		assert core_app.font_grid_set.count() == 0
		assert core_app.surfaces.len == 0
	}
}

fn test_precreate_initial_pane_uses_configured_grid_before_pty_spawn() ! {
	$if !vinix ? {
		prev_app := g_app
		defer {
			g_app = prev_app
		}

		mut cfg := configpkg.Config.default_config()
		cfg.window_width = 60
		cfg.window_height = 12
		cfg.window_padding_x = configpkg.WindowPadding{
			top_left:     8
			bottom_right: 8
		}
		cfg.window_padding_y = configpkg.WindowPadding{
			top_left:     8
			bottom_right: 8
		}
		cfg.command = configpkg.Command(configpkg.DirectCmd{
			direct: ['/bin/sh', '-c', 'exit 0']
		})

		mut core_app := core.App.create()!
		defer {
			core_app.destroy()
		}
		mut rt_app := &apprt.RuntimeApp{
			config:    cfg
			wakeup_fn: wakeup
		}
		mut app := &App{
			core:    core_app
			runtime: rt_app
			ready:   false
		}
		rt_app.user_data = app
		g_app = app
		defer {
			app.cleanup_preinit_pane()
		}

		app.precreate_initial_pane()!
		assert !isnil(app.preinit_pane)
		grid := app.preinit_pane.surface.size.grid()
		assert grid.columns == 60
		assert grid.rows == 12
		assert app.preinit_pane.host.size.width == app.preinit_pane.surface.size.screen.width
		assert app.preinit_pane.host.size.height == app.preinit_pane.surface.size.screen.height
	}
}
