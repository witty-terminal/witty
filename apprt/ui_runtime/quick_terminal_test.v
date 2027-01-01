module ui_runtime

import configpkg
import input

fn test_quick_terminal_registers_only_global_toggle_bindings() ! {
	mut config := configpkg.Config{}
	config.keybind.parse_cli('ctrl+f1=toggle_quick_terminal')!
	config.keybind.parse_cli('global:ctrl+f2=ignore')!
	config.keybind.parse_cli('global:ctrl+backquote=toggle_quick_terminal')!
	config.keybind.parse_cli('global:alt+f3=toggle_quick_terminal')!
	triggers := quick_terminal_global_triggers(&config)
	assert triggers.len == 2
	assert triggers[0] == input.Trigger.parse('ctrl+backquote')!
	assert triggers[1] == input.Trigger.parse('alt+f3')!
	vk, _ := input.win32_virtual_key(.backquote)
	assert vk == 0xc0
	config.keybind.parse_cli('clear')!
	assert quick_terminal_global_triggers(&config).len == 0
}

fn test_quick_terminal_ignores_main_window_geometry_and_state() {
	mut config := configpkg.Config{
		fullscreen:              true
		maximize:                true
		window_position_x:       i16(10)
		window_position_y:       i16(-20)
		window_save_state:       .always
		quick_terminal_position: .bottom
		quick_terminal_autohide: true
	}
	quick_terminal_window_config(mut config)
	assert !config.fullscreen && !config.maximize
	assert config.window_decoration == .none_
	assert config.window_save_state == .never
	assert config.window_position_x == none
	assert config.window_position_y == none
	assert config.quick_terminal_position == .bottom
	assert config.quick_terminal_autohide
}
