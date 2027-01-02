module core

$if linux && !vinix ? && sw_wayland ? && !sokol_wayland ? {
	import input
	import terminal

	pub struct InspectorMouseState {
	pub mut:
		last_xpos  f64
		last_ypos  f64
		last_point ?terminal.Pin
	}

	pub struct InspectorKeyEvent {
	pub mut:
		event          input.KeyEvent
		binding        []input.Action
		pty            []u8
		imgui_selected bool
	}

	pub fn InspectorKeyEvent.init(event input.KeyEvent) InspectorKeyEvent {
		return InspectorKeyEvent{
			event: event
		}
	}

	pub fn (mut event InspectorKeyEvent) deinit() {
		event.binding.clear()
		event.pty.clear()
	}

	pub struct Inspector {
	pub mut:
		mouse InspectorMouseState
	}

	pub fn Inspector.init() !Inspector {
		return error('inspector UI is unavailable in pure sw_wayland builds')
	}

	pub fn (mut _ Inspector) deinit() {}

	pub fn (mut _ Inspector) record_key_event(_ InspectorKeyEvent) bool {
		return false
	}

	pub fn (mut _ Inspector) handle_control(_ string) bool {
		return false
	}
}
