module a11y

$if linux && !vinix ? {
	import log

	#pkgconfig gio-2.0
	#include <gio/gio.h>

	@[typedef]
	struct C.GError {
		domain  u32
		code    int
		message &char
	}

	fn C.g_bus_get_sync(bus_type int, cancellable voidptr, error &&C.GError) voidptr
	fn C.g_dbus_connection_new_for_address_sync(address &char, flags int, observer voidptr, cancellable voidptr, error &&C.GError) voidptr
	fn C.g_dbus_connection_call_sync(connection voidptr, bus_name &char, object_path &char, interface_name &char, method_name &char, parameters voidptr, reply_type voidptr, flags int, timeout_msec int, cancellable voidptr, error &&C.GError) voidptr
	fn C.g_dbus_connection_emit_signal(connection voidptr, destination_bus_name &char, object_path &char, interface_name &char, signal_name &char, parameters voidptr, error &&C.GError) int
	fn C.g_dbus_node_info_new_for_xml(xml_data &char, error &&C.GError) voidptr
	fn C.g_dbus_node_info_lookup_interface(info voidptr, name &char) voidptr
	fn C.g_dbus_node_info_unref(info voidptr)
	fn C.g_dbus_connection_unregister_object(connection voidptr, registration_id u32) int
	fn C.g_variant_new_string(value &char) voidptr
	fn C.g_variant_new_int32(value i32) voidptr
	fn C.g_variant_new_tuple(children &voidptr, n_children uint) voidptr
	fn C.g_variant_get_child_value(value voidptr, index uint) voidptr
	fn C.g_variant_get_string(value voidptr, length &uint) &char
	fn C.g_variant_get_boolean(value voidptr) int
	fn C.g_variant_get_variant(value voidptr) voidptr
	fn C.g_variant_unref(value voidptr)
	fn C.g_object_unref(obj voidptr)
	fn C.g_error_free(err voidptr)

	pub const atspi_object_path = '/org/a11y/atspi/accessible/witty/terminal'
	pub const atspi_role_terminal = u32(59)
	const g_bus_type_session = 2
	const g_dbus_conn_flags_auth_client = 1
	const g_dbus_conn_flags_message_bus_conn = 2

	// AtspiBridge connects lazily to the AT-SPI2 accessibility bus over GDBus
	// (no GTK4 dependency) and publishes throttled text-changed and
	// text-caret-moved signals for Orca.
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
			mut err := &C.GError(unsafe { nil })
			bus := C.g_bus_get_sync(g_bus_type_session, unsafe { nil }, &err)
			if err != unsafe { nil } {
				C.g_error_free(err)
				b.enabled = false
				return false
			}
			b.session_bus = bus
		}
		mut err := &C.GError(unsafe { nil })
		params := [C.g_variant_new_string(c'org.a11y.Status'),
			C.g_variant_new_string(c'IsEnabled')]
		tuple := C.g_variant_new_tuple(params.data, uint(params.len))
		reply := C.g_dbus_connection_call_sync(b.session_bus, c'org.a11y.Bus',
			c'/org/a11y/bus', c'org.freedesktop.DBus.Properties', c'Get', tuple,
			unsafe { nil }, 0, 200, unsafe { nil }, &err)
		if err != unsafe { nil } {
			C.g_error_free(err)
			b.enabled = false
			return false
		}
		if reply == unsafe { nil } {
			b.enabled = false
			return false
		}
		defer { C.g_variant_unref(reply) }
		outer := C.g_variant_get_child_value(reply, 0)
		defer { C.g_variant_unref(outer) }
		inner := C.g_variant_get_variant(outer)
		defer { C.g_variant_unref(inner) }
		b.enabled = C.g_variant_get_boolean(inner) != 0
		if b.enabled && b.a11y_bus == unsafe { nil } {
			b.connect_a11y_bus()
		}
		return b.enabled
	}

	fn (mut b AtspiBridge) connect_a11y_bus() {
		if b.session_bus == unsafe { nil } {
			return
		}
		mut err := &C.GError(unsafe { nil })
		reply := C.g_dbus_connection_call_sync(b.session_bus, c'org.a11y.Bus',
			c'/org/a11y/bus', c'org.a11y.Bus', c'GetAddress', unsafe { nil },
			unsafe { nil }, 0, 200, unsafe { nil }, &err)
		if err != unsafe { nil } {
			C.g_error_free(err)
			return
		}
		if reply == unsafe { nil } {
			return
		}
		defer { C.g_variant_unref(reply) }
		addr_v := C.g_variant_get_child_value(reply, 0)
		defer { C.g_variant_unref(addr_v) }
		mut addr_len := uint(0)
		addr_c := C.g_variant_get_string(addr_v, &addr_len)
		if addr_c == unsafe { nil } || addr_len == 0 {
			return
		}
		bus := C.g_dbus_connection_new_for_address_sync(addr_c,
			g_dbus_conn_flags_auth_client | g_dbus_conn_flags_message_bus_conn,
			unsafe { nil }, unsafe { nil }, &err)
		if err != unsafe { nil } {
			log.debug('AT-SPI2 bus connect skipped')
			C.g_error_free(err)
			return
		}
		b.a11y_bus = bus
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
		mut err := &C.GError(unsafe { nil })
		params := [
			C.g_variant_new_string(&char(detail.str)),
			C.g_variant_new_int32(i32(offset)),
			C.g_variant_new_int32(i32(length)),
			C.g_variant_new_string(&char(text.str)),
		]
		tuple := C.g_variant_new_tuple(params.data, uint(params.len))
		C.g_dbus_connection_emit_signal(b.a11y_bus, unsafe { nil }, &char(atspi_object_path.str),
			c'org.a11y.atspi.Event.Object', c'TextChanged', tuple, &err)
		if err != unsafe { nil } {
			C.g_error_free(err)
		}
	}

	fn (b &AtspiBridge) emit_caret_moved(offset int) {
		mut err := &C.GError(unsafe { nil })
		params := [
			C.g_variant_new_string(c''),
			C.g_variant_new_int32(i32(offset)),
			C.g_variant_new_int32(0),
			C.g_variant_new_string(c''),
		]
		tuple := C.g_variant_new_tuple(params.data, uint(params.len))
		C.g_dbus_connection_emit_signal(b.a11y_bus, unsafe { nil }, &char(atspi_object_path.str),
			c'org.a11y.atspi.Event.Object', c'TextCaretMoved', tuple, &err)
		if err != unsafe { nil } {
			C.g_error_free(err)
		}
	}

	pub fn (mut b AtspiBridge) deinit() {
		if b.a11y_bus != unsafe { nil } {
			if b.registration_id != 0 {
				C.g_dbus_connection_unregister_object(b.a11y_bus, b.registration_id)
				b.registration_id = 0
			}
			C.g_object_unref(b.a11y_bus)
			b.a11y_bus = unsafe { nil }
		}
		if b.session_bus != unsafe { nil } {
			C.g_object_unref(b.session_bus)
			b.session_bus = unsafe { nil }
		}
		b.enabled = false
	}

	pub fn detect_platform_preferences() Preferences {
		return Preferences{}
	}
}
