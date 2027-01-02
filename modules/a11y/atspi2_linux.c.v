module a11y

$if linux && !vinix ? {
	#flag linux -ldl
	#include "@VMODROOT/modules/a11y/atspi2_dlopen.h"

	fn C.witty_atspi_bus_get_session() voidptr
	fn C.witty_atspi_query_enabled(session_bus voidptr) bool
	fn C.witty_atspi_connect_a11y_bus(session_bus voidptr) voidptr
	fn C.witty_atspi_emit_text_changed(a11y_bus voidptr, obj_path &char, detail &char, offset i32, length i32, text &char)
	fn C.witty_atspi_emit_caret_moved(a11y_bus voidptr, obj_path &char, offset i32)
	fn C.witty_atspi_unregister_and_unref(a11y_bus voidptr, reg_id u32)
	fn C.witty_atspi_unref(obj voidptr)

	pub const atspi_object_path = '/org/a11y/atspi/accessible/witty/terminal'
	pub const atspi_role_terminal = u32(59)

	// AtspiBridge connects lazily to the AT-SPI2 accessibility bus by
	// dlopening libgio-2.0.so.0 on demand (zero DT_NEEDED/RSS when no DBus
	// session bus or screen reader is active, and no GTK4 dependency).
	pub struct AtspiBridge {
	pub mut:
		session_bus     voidptr = unsafe { nil }
		a11y_bus        voidptr = unsafe { nil }
		enabled         bool
		registration_id u32
	}

	pub fn AtspiBridge.init() AtspiBridge {
		mut bridge := AtspiBridge{}
		bridge.poll_enabled()
		return bridge
	}

	// poll_enabled queries org.a11y.Status.IsEnabled on the session bus and
	// opens the AT-SPI2 bus only when a screen reader is active.
	pub fn (mut b AtspiBridge) poll_enabled() bool {
		if b.session_bus == unsafe { nil } {
			bus := C.witty_atspi_bus_get_session()
			if bus == unsafe { nil } {
				b.enabled = false
				return false
			}
			b.session_bus = bus
		}
		b.enabled = C.witty_atspi_query_enabled(b.session_bus)
		if b.enabled && b.a11y_bus == unsafe { nil } {
			b.a11y_bus = C.witty_atspi_connect_a11y_bus(b.session_bus)
		}
		return b.enabled
	}

	pub fn (b &AtspiBridge) is_active() bool {
		return b.enabled && b.a11y_bus != unsafe { nil }
	}

	// publish_update emits AT-SPI2 Object.TextChanged and Object.TextCaretMoved
	// signals on the accessibility bus when a screen reader is active.
	pub fn (b &AtspiBridge) publish_update(events &UpdateEvents) {
		if !b.is_active() {
			return
		}
		if delta := events.text_delta {
			if delta.removed_len > 0 {
				b.emit_text_changed('delete', delta.offset, delta.removed_len, delta.removed)
			}
			if delta.inserted.len > 0 {
				b.emit_text_changed('insert', delta.offset, delta.inserted.runes().len,
					delta.inserted)
			}
		}
		if events.caret_moved {
			b.emit_caret_moved(events.caret_offset)
		}
	}

	fn (b &AtspiBridge) emit_text_changed(detail string, offset int, length int, text string) {
		C.witty_atspi_emit_text_changed(b.a11y_bus, &char(atspi_object_path.str),
			&char(detail.str), i32(offset), i32(length), &char(text.str))
	}

	fn (b &AtspiBridge) emit_caret_moved(offset int) {
		C.witty_atspi_emit_caret_moved(b.a11y_bus, &char(atspi_object_path.str), i32(offset))
	}

	pub fn (mut b AtspiBridge) deinit() {
		if b.a11y_bus != unsafe { nil } {
			C.witty_atspi_unregister_and_unref(b.a11y_bus, b.registration_id)
			b.registration_id = 0
			b.a11y_bus = unsafe { nil }
		}
		if b.session_bus != unsafe { nil } {
			C.witty_atspi_unref(b.session_bus)
			b.session_bus = unsafe { nil }
		}
		b.enabled = false
	}

	pub fn detect_platform_preferences() Preferences {
		return Preferences{}
	}
}
