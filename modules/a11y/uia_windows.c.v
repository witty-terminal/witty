module a11y

$if windows {
	#flag windows -DNTDDI_VERSION=0x0A000006
	#include "@VMODROOT/modules/a11y/uia_windows.h"

	fn C.witty_uia_clients_are_listening() int
	fn C.witty_uia_raise_text_event(provider voidptr, event_id int)
	fn C.witty_win_prefers_reduced_motion() int
	fn C.witty_win_prefers_high_contrast() int

	pub const uia_text_changed_event_id = 20015
	pub const uia_text_selection_changed_event_id = 20014

	// UiaBridge integrates lazily with Windows UI Automation (NVDA/JAWS) via
	// dynamic uiautomationcore.dll loading so MinGW builds need no extra libs.
	pub struct UiaBridge {
	pub mut:
		provider voidptr = unsafe { nil }
		enabled  bool
	}

	pub fn UiaBridge.init() UiaBridge {
		mut bridge := UiaBridge{}
		bridge.poll_enabled()
		return bridge
	}

	pub fn (mut b UiaBridge) poll_enabled() bool {
		b.enabled = C.witty_uia_clients_are_listening() != 0
		return b.enabled
	}

	pub fn (b &UiaBridge) is_active() bool {
		return b.enabled
	}

	pub fn (b &UiaBridge) publish_update(events &UpdateEvents) {
		if !b.enabled || b.provider == unsafe { nil } {
			return
		}
		if events.text_delta != none {
			C.witty_uia_raise_text_event(b.provider, uia_text_changed_event_id)
		}
		if events.caret_moved || events.selection_changed {
			C.witty_uia_raise_text_event(b.provider, uia_text_selection_changed_event_id)
		}
	}

	pub fn (mut b UiaBridge) deinit() {
		b.provider = unsafe { nil }
		b.enabled = false
	}

	pub fn detect_platform_preferences() Preferences {
		return Preferences{
			reduced_motion: C.witty_win_prefers_reduced_motion() != 0
			high_contrast:  C.witty_win_prefers_high_contrast() != 0
		}
	}
}
