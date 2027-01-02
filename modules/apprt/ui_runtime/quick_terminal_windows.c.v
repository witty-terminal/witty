@[has_globals]
module ui_runtime

import configpkg
import input
import log
import os
import sokol.sapp

#flag windows -lcomctl32
#include "@VMODROOT/modules/apprt/ui_runtime/quick_terminal_windows.h"

fn C.witty_quick_init(hwnd voidptr, parent u32, autohide int, toggle fn ()) int
fn C.witty_quick_cleanup(hwnd voidptr)
fn C.witty_quick_register(hwnd voidptr, mods u32, vk u32) int
fn C.witty_quick_unregister(hwnd voidptr)
fn C.witty_quick_notify(pid int)
fn C.witty_quick_focused(hwnd voidptr) int
fn C.witty_quick_hide(hwnd voidptr)
fn C.witty_quick_work_area(mouse int, x &int, y &int, w &int, h &int) int
fn C.witty_quick_show(hwnd voidptr, x int, y int, w int, h int) int
fn C.VkKeyScanW(codepoint u16) i16

const quick_parent_env = 'WITTY_QUICK_TERMINAL_PARENT'

__global (
	quick_parent u32
	quick_child  &os.Process = unsafe { nil }
	quick_hwnd   voidptr
)

fn is_quick_terminal() bool {
	return quick_parent != 0
}

fn prepare_quick_terminal(mut config configpkg.Config) {
	quick_parent = os.getenv(quick_parent_env).u32()
	if is_quick_terminal() {
		// Do not let shells or new normal windows inherit the dropdown role.
		os.unsetenv(quick_parent_env)
		quick_terminal_window_config(mut config)
	}
}

fn configure_quick_terminal(hwnd voidptr, config &configpkg.Config) {
	if g_app.screenshot != '' {
		return
	}
	first := isnil(quick_hwnd)
	if C.witty_quick_init(hwnd, quick_parent, int(config.quick_terminal_autohide),
		quick_terminal_message) == 0 {
		log.warn('Failed to install Quick Terminal window hook')
		return
	}
	quick_hwnd = hwnd
	if is_quick_terminal() {
		if first && !show_quick_terminal(config) {
			log.warn('Failed to position Quick Terminal')
		}
		return
	}
	C.witty_quick_unregister(hwnd)
	for trigger in quick_terminal_global_triggers(config) {
		mut mods := quick_terminal_win_hotkey_mods(trigger.mods)
		mut vk := u32(0)
		match trigger.key {
			input.TriggerKeyPhysical {
				code, _ := input.win32_virtual_key(trigger.key.key)
				vk = code
			}
			input.TriggerKeyUnicode {
				if trigger.key.codepoint > 0xffff { continue }
				code := C.VkKeyScanW(u16(trigger.key.codepoint))
				if code == -1 { continue }
				vk = u32(code & 0xff)
				if code & 0x100 != 0 { mods |= win_mod_shift }
				if code & 0x200 != 0 { mods |= win_mod_control }
				if code & 0x400 != 0 { mods |= win_mod_alt }
			}
			else { continue }
		}
		if C.witty_quick_register(hwnd, mods, vk) == 0 {
			log.warn('Could not register global quick terminal shortcut ${trigger.format()}')
		}
	}
}

fn cleanup_quick_terminal() {
	if !isnil(quick_hwnd) {
		C.witty_quick_cleanup(quick_hwnd)
		quick_hwnd = unsafe { nil }
	}
}

// Called by the Sokol window subclass on the UI thread.
fn quick_terminal_message() {
	if !isnil(g_app) && g_app.ready {
		if !toggle_quick_terminal_platform(&g_app.runtime.config) {
			log.warn('Failed to toggle Quick Terminal')
		}
	}
}

fn show_quick_terminal(config &configpkg.Config) bool {
	mut x, mut y, mut width, mut height := 0, 0, 0, 0
	if C.witty_quick_work_area(int(config.quick_terminal_screen == .mouse), &x, &y, &width, &height) == 0 {
		return false
	}
	rect := quick_terminal_rect(width, height, config.quick_terminal_position, config.quick_terminal_size)
	return C.witty_quick_show(quick_hwnd, x + int(rect.x), y + int(rect.y), int(rect.width),
		int(rect.height)) != 0
}

fn toggle_quick_terminal_platform(config &configpkg.Config) bool {
	if !sapp.isvalid() || isnil(quick_hwnd) {
		return false
	}
	if is_quick_terminal() {
		if C.witty_quick_focused(quick_hwnd) != 0 {
			C.witty_quick_hide(quick_hwnd)
			return true
		}
		return show_quick_terminal(config)
	}
	if !isnil(quick_child) {
		if quick_child.is_alive() {
			C.witty_quick_notify(quick_child.pid)
			return true
		}
		quick_child.wait()
		quick_child.close()
	}
	// Sokol owns one HWND per process. As with new_window, launch a separate
	// instance, preserving its PTY across hide/show without hiding the caller.
	mut child := os.new_process(os.executable())
	mut env := os.environ()
	env[quick_parent_env] = os.getpid().str()
	child.set_environment(env)
	mut args := ['--quick-terminal-position=${config.quick_terminal_position}',
		'--quick-terminal-autohide=${config.quick_terminal_autohide}']
	if size := config.quick_terminal_size.format_entry() {
		args << '--quick-terminal-size=${size}'
	}
	if config.quick_terminal_screen == .mouse {
		args << '--quick-terminal-screen=mouse'
	}
	child.set_args(args)
	child.run()
	if child.pid <= 0 {
		quick_child = unsafe { nil }
		return false
	}
	quick_child = child
	return true
}
