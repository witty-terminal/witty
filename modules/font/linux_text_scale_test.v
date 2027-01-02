module font

import encoding.binary
import math

fn test_linux_text_scaling_sanitize_and_dbus_parse() {
	$if linux && !vinix ? {
		assert C.witty_linux_sanitize_text_scale(1.1818) == 1.1818
		assert C.witty_linux_sanitize_text_scale(1.0) == 1.0
		assert C.witty_linux_sanitize_text_scale(0.0) == 1.0
		assert C.witty_linux_sanitize_text_scale(-1.5) == 1.0
		assert C.witty_linux_sanitize_text_scale(math.nan()) == 1.0
		assert C.witty_linux_sanitize_text_scale(math.inf(1)) == 1.0
		assert C.witty_linux_sanitize_text_scale(0.25) == 0.5
		assert C.witty_linux_sanitize_text_scale(9.0) == 4.0

		// Nested variant v(v(d)) matching org.freedesktop.portal.Settings.Read.
		mut nested := []u8{len: 16}
		nested[0] = 1
		nested[1] = `v`
		nested[2] = 0
		nested[3] = 1
		nested[4] = `d`
		nested[5] = 0
		binary.little_endian_put_u64(mut nested[8..16], math.f64_bits(1.1818))
		mut ok := i32(0)
		parsed := C.witty_linux_parse_text_scale_dbus_body(nested.data, u32(nested.len), &ok)
		assert ok == 1
		assert math.abs(parsed - 1.1818) < 1e-9

		// Single variant v(d).
		mut single := []u8{len: 16}
		single[0] = 1
		single[1] = `d`
		single[2] = 0
		binary.little_endian_put_u64(mut single[8..16], math.f64_bits(1.25))
		ok = 0
		parsed_single := C.witty_linux_parse_text_scale_dbus_body(single.data, u32(single.len), &ok)
		assert ok == 1
		assert math.abs(parsed_single - 1.25) < 1e-9

		// Out-of-range value clamps to 4.0.
		binary.little_endian_put_u64(mut nested[8..16], math.f64_bits(10.0))
		ok = 0
		assert C.witty_linux_parse_text_scale_dbus_body(nested.data, u32(nested.len), &ok) == 4.0
		assert ok == 1

		// Invalid signature or truncated body fails closed to 1.0 with ok=0.
		mut wrong_sig := nested.clone()
		wrong_sig[4] = `s`
		ok = 1
		assert C.witty_linux_parse_text_scale_dbus_body(wrong_sig.data, u32(wrong_sig.len), &ok) == 1.0
		assert ok == 0

		ok = 1
		assert C.witty_linux_parse_text_scale_dbus_body(nested.data, 12, &ok) == 1.0
		assert ok == 0
	} $else {
		assert linux_text_scaling_factor() == f32(1.0)
	}
}
