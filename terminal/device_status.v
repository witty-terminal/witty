module terminal

// Translated from ghostty/src/terminal/device_status.zig

// An enum of the available device status requests.
//
// In Zig this is a comptime-generated enum(u16) where the tag packs the
// value and question bit into a u16 using a packed struct. In V we represent
// it as a regular enum and provide from_int/to_tag helpers.
pub enum DeviceStatusRequest as u16 {
	operating_status  = 5 // value=5, question=false
	cursor_position   = 6 // value=6, question=false
	printer_status    = 32783 // value=15, question=true
	udk_status        = 32793 // value=25, question=true
	locator_status    = 32823 // value=55, question=true
	locator_type      = 32824 // value=56, question=true
	macro_space       = 32830 // value=62, question=true
	data_integrity    = 32843 // value=75, question=true
	multiple_sessions = 32853 // value=85, question=true
	color_scheme      = 33764 // value=996, question=true
	visibility        = 33766 // value=998, question=true
}

// The tag type for our enum is a u16 but we use a packed value
// in order to pack the question bit into the tag. The "u16" size is
// chosen somewhat arbitrarily to match the largest expected size
// we see as a multiple of 8 bits.
//
// Layout: bits 0-14 are the value (u15), bit 15 is the question flag.
pub struct DeviceStatusTag {
mut:
	data u16
}

pub fn DeviceStatusTag.init(value u16, question bool) DeviceStatusTag {
	assert value <= 0x7fff
	return DeviceStatusTag{
		data: value | (u16(question) << 15)
	}
}

pub fn (self DeviceStatusTag) value() u16 {
	return self.data & 0x7fff
}

pub fn (self DeviceStatusTag) question() bool {
	return self.data & 0x8000 != 0
}

// Pack a DeviceStatusTag into a u16.
// Bit 15 = question, bits 0-14 = value.
pub fn (self DeviceStatusTag) to_u16() u16 {
	return self.data
}

// Unpack a u16 into a DeviceStatusTag.
pub fn DeviceStatusTag.from_u16(v u16) DeviceStatusTag {
	return DeviceStatusTag{
		data: v
	}
}

// A single entry of a possible device status request we support. The
// "question" field determines if it is valid with or without the "?"
// prefix.

// The full list of device status request entries.
// (In Zig these are comptime constants used to generate the enum.)

// Build a DeviceStatusRequest from a numeric value and question flag,
// or return none if the combination is not recognized.
pub fn req_from_int(v u16, question bool) ?DeviceStatusRequest {
	if !question {
		return match v {
			5 { .operating_status }
			6 { .cursor_position }
			else { none }
		}
	}
	return match v {
		15 { .printer_status }
		25 { .udk_status }
		55 { .locator_status }
		56 { .locator_type }
		62 { .macro_space }
		75 { .data_integrity }
		85 { .multiple_sessions }
		996 { .color_scheme }
		998 { .visibility }
		else { none }
	}
}

// Returns the DeviceStatusTag for a given request.
pub fn (self DeviceStatusRequest) tag() DeviceStatusTag {
	return DeviceStatusTag.from_u16(u16(self))
}
