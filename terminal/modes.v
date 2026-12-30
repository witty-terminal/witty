module terminal

// Terminal modes mapping table and lookup functions.
// Translated from Ghostty's terminal/modes.zig.
//
// This file contains the mode entry table that maps terminal protocol
// mode values (ANSI and DEC) to our internal Mode enum, and the
// mode_from_int lookup function.
//
// V represents Ghostty's generated packed mode struct as a u64. The bit order
// follows mode_entries while Mode itself retains its packed protocol tag.

pub struct ModePacked {
pub mut:
	data u64
}

pub struct ModeState {
pub mut:
	values  ModePacked
	saved   ModePacked
	default ModePacked
}

pub enum Mode as u16 {
	disable_keyboard                   = 32770
	insert                             = 32772
	send_receive_mode                  = 32780
	linefeed                           = 32788
	bidi                               = 32776
	cursor_keys                        = 1
	column_132                         = 3
	slow_scroll                        = 4
	reverse_colors                     = 5
	origin                             = 6
	wraparound                         = 7
	autorepeat                         = 8
	mouse_event_x10                    = 9
	cursor_blinking                    = 12
	cursor_visible                     = 25
	enable_mode_3                      = 40
	reverse_wrap                       = 45
	alt_screen_legacy                  = 47
	keypad_keys                        = 66
	enable_left_and_right_margin       = 69
	sixel_scrolling                    = 80
	mouse_event_normal                 = 1000
	mouse_event_button                 = 1002
	mouse_event_any                    = 1003
	focus_event                        = 1004
	mouse_format_utf8                  = 1005
	mouse_format_sgr                   = 1006
	mouse_alternate_scroll             = 1007
	mouse_format_urxvt                 = 1015
	mouse_format_sgr_pixels            = 1016
	ignore_keypad_with_numlock         = 1035
	alt_esc_prefix                     = 1036
	alt_sends_escape                   = 1039
	reverse_wrap_extended              = 1045
	alt_screen                         = 1047
	save_cursor                        = 1048
	alt_screen_save_cursor_clear_enter = 1049
	bracketed_paste                    = 2004
	synchronized_output                = 2026
	grapheme_cluster                   = 2027
	report_color_scheme                = 2031
	report_visibility                  = 2033
	in_band_size_reports               = 2048
	win32_input_mode                   = 9001
}

// The packed protocol tag underlying Mode. Bits 0-14 retain the numeric mode
// value and bit 15 distinguishes ANSI modes from DEC private modes.
pub struct ModeTag {
mut:
	data u16
}

pub fn ModeTag.init(value u16, ansi bool) ModeTag {
	assert value <= 0x7fff
	return ModeTag{
		data: value | (u16(ansi) << 15)
	}
}

pub fn ModeTag.from_u16(value u16) ModeTag {
	return ModeTag{
		data: value
	}
}

pub fn (self ModeTag) value() u16 {
	return self.data & 0x7fff
}

pub fn (self ModeTag) ansi() bool {
	return self.data & 0x8000 != 0
}

pub fn (self ModeTag) int() u16 {
	return self.data
}

pub fn (self Mode) tag() ModeTag {
	return ModeTag.from_u16(u16(self))
}

// ============================================================
// ModeEntry - a single entry in the mode table
// ============================================================

// A single entry of a possible mode we support. This is used to
// map protocol-level mode values (e.g., DEC mode 25 for cursor visible)
// to our internal Mode enum values.
struct ModeEntry {
	// The internal Mode enum value.
	mode Mode
	// The protocol-level value (e.g., 25 for cursor_visible).
	value u16
	// True if this is an ANSI mode, false if it is a DEC mode (?-prefixed).
	ansi bool
	// The default value for this mode (true = enabled by default).
	default_val bool
	// If true, this mode is disabled and will not be settable or queryable.
	disabled bool
}

// The full list of mode entries. For documentation see how
// they are used within Ghostty or search for their values.
// It is not valuable to redocument them all here.
//
// The order matches the Zig source for easy cross-reference.
const mode_entries = [
	// ANSI modes
	ModeEntry{ mode: .disable_keyboard, value: 2, ansi: true, default_val: false },
	ModeEntry{ mode: .insert, value: 4, ansi: true, default_val: false },
	ModeEntry{ mode: .send_receive_mode, value: 12, ansi: true, default_val: true },
	ModeEntry{ mode: .linefeed, value: 20, ansi: true, default_val: false },

	// DEC modes
	ModeEntry{ mode: .cursor_keys, value: 1, ansi: false, default_val: false },
	ModeEntry{ mode: .column_132, value: 3, ansi: false, default_val: false },
	ModeEntry{ mode: .slow_scroll, value: 4, ansi: false, default_val: false },
	ModeEntry{ mode: .reverse_colors, value: 5, ansi: false, default_val: false },
	ModeEntry{ mode: .origin, value: 6, ansi: false, default_val: false },
	ModeEntry{ mode: .wraparound, value: 7, ansi: false, default_val: true },
	ModeEntry{ mode: .autorepeat, value: 8, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_event_x10, value: 9, ansi: false, default_val: false },
	ModeEntry{ mode: .cursor_blinking, value: 12, ansi: false, default_val: false },
	ModeEntry{ mode: .cursor_visible, value: 25, ansi: false, default_val: true },
	ModeEntry{ mode: .enable_mode_3, value: 40, ansi: false, default_val: false },
	ModeEntry{ mode: .reverse_wrap, value: 45, ansi: false, default_val: false },
	ModeEntry{ mode: .alt_screen_legacy, value: 47, ansi: false, default_val: false },
	ModeEntry{ mode: .keypad_keys, value: 66, ansi: false, default_val: false },
	ModeEntry{ mode: .enable_left_and_right_margin, value: 69, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_event_normal, value: 1000, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_event_button, value: 1002, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_event_any, value: 1003, ansi: false, default_val: false },
	ModeEntry{ mode: .focus_event, value: 1004, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_format_utf8, value: 1005, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_format_sgr, value: 1006, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_alternate_scroll, value: 1007, ansi: false, default_val: true },
	ModeEntry{ mode: .mouse_format_urxvt, value: 1015, ansi: false, default_val: false },
	ModeEntry{ mode: .mouse_format_sgr_pixels, value: 1016, ansi: false, default_val: false },
	ModeEntry{ mode: .ignore_keypad_with_numlock, value: 1035, ansi: false, default_val: true },
	ModeEntry{ mode: .alt_esc_prefix, value: 1036, ansi: false, default_val: true },
	ModeEntry{ mode: .alt_sends_escape, value: 1039, ansi: false, default_val: false },
	ModeEntry{ mode: .reverse_wrap_extended, value: 1045, ansi: false, default_val: false },
	ModeEntry{ mode: .alt_screen, value: 1047, ansi: false, default_val: false },
	ModeEntry{ mode: .save_cursor, value: 1048, ansi: false, default_val: false },
	ModeEntry{ mode: .alt_screen_save_cursor_clear_enter, value: 1049, ansi: false, default_val: false },
	ModeEntry{ mode: .bracketed_paste, value: 2004, ansi: false, default_val: false },
	ModeEntry{ mode: .synchronized_output, value: 2026, ansi: false, default_val: false },
	ModeEntry{ mode: .grapheme_cluster, value: 2027, ansi: false, default_val: false },
	ModeEntry{ mode: .report_color_scheme, value: 2031, ansi: false, default_val: false },
	ModeEntry{ mode: .in_band_size_reports, value: 2048, ansi: false, default_val: false },
	ModeEntry{ mode: .win32_input_mode, value: 9001, ansi: false, default_val: false },
	ModeEntry{ mode: .report_visibility, value: 2033, ansi: false, default_val: false },
	ModeEntry{ mode: .bidi, value: 8, ansi: true, default_val: false },
	ModeEntry{ mode: .sixel_scrolling, value: 80, ansi: false, default_val: false },
]

// Build the default ModePacked from the mode table's default flags. This
// mirrors ghostty's ModeState.default, which is derived from each entry's
// `.default`. Modes default to false unless their table entry says otherwise.
pub fn build_default_modes() ModePacked {
	mut data := u64(0)
	for i, entry in mode_entries {
		if entry.default_val {
			data |= u64(1) << i
		}
	}
	return ModePacked{
		data: data
	}
}

@[inline; noalloc]
fn mode_mask(mode Mode) u64 {
	return match mode {
		.disable_keyboard { u64(1) << 0 }
		.insert { u64(1) << 1 }
		.send_receive_mode { u64(1) << 2 }
		.linefeed { u64(1) << 3 }
		.cursor_keys { u64(1) << 4 }
		.column_132 { u64(1) << 5 }
		.slow_scroll { u64(1) << 6 }
		.reverse_colors { u64(1) << 7 }
		.origin { u64(1) << 8 }
		.wraparound { u64(1) << 9 }
		.autorepeat { u64(1) << 10 }
		.mouse_event_x10 { u64(1) << 11 }
		.cursor_blinking { u64(1) << 12 }
		.cursor_visible { u64(1) << 13 }
		.enable_mode_3 { u64(1) << 14 }
		.reverse_wrap { u64(1) << 15 }
		.alt_screen_legacy { u64(1) << 16 }
		.keypad_keys { u64(1) << 17 }
		.enable_left_and_right_margin { u64(1) << 18 }
		.sixel_scrolling { u64(1) << 43 }
		.mouse_event_normal { u64(1) << 19 }
		.mouse_event_button { u64(1) << 20 }
		.mouse_event_any { u64(1) << 21 }
		.focus_event { u64(1) << 22 }
		.mouse_format_utf8 { u64(1) << 23 }
		.mouse_format_sgr { u64(1) << 24 }
		.mouse_alternate_scroll { u64(1) << 25 }
		.mouse_format_urxvt { u64(1) << 26 }
		.mouse_format_sgr_pixels { u64(1) << 27 }
		.ignore_keypad_with_numlock { u64(1) << 28 }
		.alt_esc_prefix { u64(1) << 29 }
		.alt_sends_escape { u64(1) << 30 }
		.reverse_wrap_extended { u64(1) << 31 }
		.alt_screen { u64(1) << 32 }
		.save_cursor { u64(1) << 33 }
		.alt_screen_save_cursor_clear_enter { u64(1) << 34 }
		.bracketed_paste { u64(1) << 35 }
		.synchronized_output { u64(1) << 36 }
		.grapheme_cluster { u64(1) << 37 }
		.report_color_scheme { u64(1) << 38 }
		.in_band_size_reports { u64(1) << 39 }
		.win32_input_mode { u64(1) << 40 }
		.report_visibility { u64(1) << 41 }
		.bidi { u64(1) << 42 }
	}
}

@[inline; noalloc]
pub fn (self ModeState) get(mode Mode) bool {
	return (self.values.data & mode_mask(mode)) != 0
}

@[inline; noalloc]
pub fn (mut self ModeState) set(mode Mode, val bool) {
	mask := mode_mask(mode)
	if val {
		self.values.data = self.values.data | mask
	} else {
		self.values.data = self.values.data & ~mask
	}
}

@[inline; noalloc]
pub fn (mut self ModeState) reset() {
	self.values = self.default
	self.saved = ModePacked{}
}

@[inline; noalloc]
pub fn (mut self ModeState) save(mode Mode) {
	mask := mode_mask(mode)
	if (self.values.data & mask) != 0 {
		self.saved.data = self.saved.data | mask
	} else {
		self.saved.data = self.saved.data & ~mask
	}
}

@[inline; noalloc]
pub fn (mut self ModeState) restore(mode Mode) bool {
	mask := mode_mask(mode)
	val := (self.saved.data & mask) != 0
	if val {
		self.values.data = self.values.data | mask
	} else {
		self.values.data = self.values.data & ~mask
	}
	return val
}

// ============================================================
// mode_from_int - look up a Mode from a protocol value
// ============================================================

// Look up a Mode from its protocol-level integer value and whether
// it is an ANSI mode or a DEC mode. Returns none if the value does
// not correspond to any known (and enabled) mode.
//
// For example:
//   mode_from_int(25, false) returns ?Mode(.cursor_visible)  -- DEC mode 25
//   mode_from_int(4, true)  returns ?Mode(.insert)           -- ANSI mode 4
//   mode_from_int(9, true)  returns none                     -- 9 is DEC, not ANSI
pub fn mode_from_int(v u16, ansi bool) ?Mode {
	for entry in mode_entries {
		if !entry.disabled && entry.value == v && entry.ansi == ansi {
			return entry.mode
		}
	}
	return none
}

// ============================================================
// mode_entry_for - look up the ModeEntry for a given Mode
// ============================================================

// Returns the ModeEntry for the given Mode. This provides access
// to the protocol-level value, whether it is ANSI or DEC, and
// the default value.
pub fn mode_entry_for(mode Mode) ?ModeEntry {
	for entry in mode_entries {
		if entry.mode == mode {
			return entry
		}
	}
	return none
}

// ============================================================
// mode_value - get the protocol integer value for a Mode
// ============================================================

// Returns the protocol-level integer value for the given mode.
// For example, mode_value(.cursor_visible) returns 25.
pub fn mode_value(mode Mode) u16 {
	return u16(mode) & 0x7fff
}

// ============================================================
// mode_is_ansi - check if a Mode is an ANSI mode
// ============================================================

// Returns true if the given mode is an ANSI mode (as opposed to
// a DEC private mode).
pub fn mode_is_ansi(mode Mode) bool {
	return (u16(mode) & (u16(1) << 15)) != 0
}
