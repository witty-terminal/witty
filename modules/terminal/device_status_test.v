module terminal

// Tests for device_status.v (translated from device_status.zig)

fn test_device_status_tag_order() {
	// Zig test "order": tag with value=1 should pack to integer 1
	t := DeviceStatusTag.init(1, false)
	int_val := t.to_u16()
	assert int_val == u16(1)
	assert sizeof(DeviceStatusTag) == 2
}

fn test_device_status_tag_roundtrip() {
	t := DeviceStatusTag.init(996, true)
	packed := t.to_u16()
	unpacked := DeviceStatusTag.from_u16(packed)
	assert unpacked.value() == 996
	assert unpacked.question() == true
}

fn test_device_status_tag_no_question() {
	t := DeviceStatusTag.init(5, false)
	packed := t.to_u16()
	unpacked := DeviceStatusTag.from_u16(packed)
	assert unpacked.value() == 5
	assert unpacked.question() == false
}

fn test_device_status_req_from_int() {
	r1 := req_from_int(5, false) or { panic('expected value') }
	assert r1 == .operating_status

	r2 := req_from_int(6, false) or { panic('expected value') }
	assert r2 == .cursor_position

	r3 := req_from_int(996, true) or { panic('expected value') }
	assert r3 == .color_scheme

	assert (req_from_int(15, true) or { panic('expected value') }) == .printer_status
	assert (req_from_int(25, true) or { panic('expected value') }) == .udk_status
	assert (req_from_int(55, true) or { panic('expected value') }) == .locator_status
	assert (req_from_int(56, true) or { panic('expected value') }) == .locator_type
	assert (req_from_int(62, true) or { panic('expected value') }) == .macro_space
	assert (req_from_int(75, true) or { panic('expected value') }) == .data_integrity
	assert (req_from_int(85, true) or { panic('expected value') }) == .multiple_sessions
	assert (req_from_int(998, true) or { panic('expected value') }) == .visibility
}

fn test_device_status_req_from_int_invalid() {
	// Wrong question flag
	assert req_from_int(5, true) == none
	assert req_from_int(996, false) == none
	assert req_from_int(15, false) == none
	assert req_from_int(25, false) == none
	assert req_from_int(55, false) == none
	assert req_from_int(56, false) == none
	assert req_from_int(62, false) == none
	assert req_from_int(75, false) == none
	assert req_from_int(85, false) == none
	assert req_from_int(998, false) == none

	// Unknown value
	assert req_from_int(999, false) == none
	assert req_from_int(0, false) == none
}

fn test_device_status_req_tag() {
	r := DeviceStatusRequest.operating_status
	t := r.tag()
	assert t.value() == 5
	assert t.question() == false

	r2 := DeviceStatusRequest.color_scheme
	t2 := r2.tag()
	assert t2.value() == 996
	assert t2.question() == true
}

fn test_device_status_request_uses_packed_tag_values() {
	assert u16(DeviceStatusRequest.operating_status) == 5
	assert u16(DeviceStatusRequest.cursor_position) == 6
	assert u16(DeviceStatusRequest.printer_status) == (u16(1) << 15) | 15
	assert u16(DeviceStatusRequest.udk_status) == (u16(1) << 15) | 25
	assert u16(DeviceStatusRequest.locator_status) == (u16(1) << 15) | 55
	assert u16(DeviceStatusRequest.locator_type) == (u16(1) << 15) | 56
	assert u16(DeviceStatusRequest.macro_space) == (u16(1) << 15) | 62
	assert u16(DeviceStatusRequest.data_integrity) == (u16(1) << 15) | 75
	assert u16(DeviceStatusRequest.multiple_sessions) == (u16(1) << 15) | 85
	assert u16(DeviceStatusRequest.color_scheme) == (u16(1) << 15) | 996
	assert u16(DeviceStatusRequest.visibility) == (u16(1) << 15) | 998
}
