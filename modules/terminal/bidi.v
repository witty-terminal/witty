module terminal

// Clean-room MIT implementation of the Unicode Bidirectional Algorithm (UAX #9)
// for terminal rows. Pure ASCII/LTR rows take an immediate O(n) range-check
// bypass with zero allocations.

// BidiClass represents the bidirectional character types defined in UAX #9 Table 4.
pub enum BidiClass as u8 {
	l // Left-to-Right
	r // Right-to-Left
	al // Right-to-Left Arabic
	en // European Number
	es // European Number Separator
	et // European Number Terminator
	an // Arabic Number
	cs // Common Number Separator
	nsm // Nonspacing Mark
	bn // Boundary Neutral
	b // Paragraph Separator
	s // Segment Separator
	ws // Whitespace
	on // Other Neutral
	lre // Left-to-Right Embedding (U+202A)
	lro // Left-to-Right Override (U+202D)
	rle // Right-to-Left Embedding (U+202B)
	rlo // Right-to-Left Override (U+202E)
	pdf // Pop Directional Format (U+202C)
	lri // Left-to-Right Isolate (U+2066)
	rli // Right-to-Left Isolate (U+2067)
	fsi // First Strong Isolate (U+2068)
	pdi // Pop Directional Isolate (U+2069)
}

// BidiDirection represents an explicit paragraph or string base direction
// configured via ECMA-48 SCP / SPD / SDS controls.
pub enum BidiDirection as u8 {
	auto = 0
	ltr  = 1
	rtl  = 2
}

// ArabicJoiningType classifies Arabic contextual shaping behavior (Unicode
// ArabicShaping.txt categories) for clean modular layout inspection.
pub enum ArabicJoiningType as u8 {
	non_joining
	right_joining
	dual_joining
	join_causing
	transparent
}

// BidiState holds ECMA-48 bidirectional control state on a Terminal.
// ECMA-48 BDSM (ANSI SM/RM 8) is stored in Terminal.modes as Mode.bidi:
//   reset (false, default) = IMPLICIT (UAX #9 reordering enabled)
//   set   (true)           = EXPLICIT (implicit reordering disabled)
pub struct BidiState {
pub mut:
	presentation_direction BidiDirection = .auto
	character_path         BidiDirection = .auto
	directed_string        BidiDirection = .auto
}

// base_level returns an explicit paragraph embedding level (0=LTR, 1=RTL)
// requested by ECMA-48 controls, or none for UAX #9 P2/P3 auto-detection.
pub fn (self BidiState) base_level() ?u8 {
	if self.directed_string == .rtl {
		return u8(1)
	}
	if self.directed_string == .ltr {
		return u8(0)
	}
	if self.character_path == .rtl {
		return u8(1)
	}
	if self.character_path == .ltr {
		return u8(0)
	}
	if self.presentation_direction == .rtl {
		return u8(1)
	}
	if self.presentation_direction == .ltr {
		return u8(0)
	}
	return none
}

pub fn (mut self BidiState) reset() {
	self.presentation_direction = .auto
	self.character_path = .auto
	self.directed_string = .auto
}

// BidiRow stores per-row resolved embedding levels and visual/logical column
// mappings. When `active` is false, the row is pure LTR identity order and
// all lookup helpers return identity with zero memory overhead.
pub struct BidiRow {
pub mut:
	active     bool
	base_level u8
	levels     []u8
	v2l        []u16
	l2v        []u16
}

@[inline; noalloc]
pub fn (self &BidiRow) logical_col(visual_col u16) u16 {
	if !self.active || int(visual_col) >= self.v2l.len {
		return visual_col
	}
	return unsafe { self.v2l[visual_col] }
}

@[inline; noalloc]
pub fn (self &BidiRow) visual_col(logical_col u16) u16 {
	if !self.active || int(logical_col) >= self.l2v.len {
		return logical_col
	}
	return unsafe { self.l2v[logical_col] }
}

@[inline; noalloc]
pub fn (self &BidiRow) level_at(logical_col u16) u8 {
	if !self.active || int(logical_col) >= self.levels.len {
		return self.base_level
	}
	return unsafe { self.levels[logical_col] }
}

@[inline; noalloc]
pub fn (self &BidiRow) is_rtl_at(logical_col u16) bool {
	return (self.level_at(logical_col) & 1) == 1
}

// visual_selection_bounds returns the tightest inclusive [min_vx, max_vx]
// visual span covering the logical interval [sel_start, sel_end].
// Note: individual cell rendering still checks logical column membership so
// discontiguous visual ranges on mixed LTR/RTL lines highlight accurately.
pub fn (self &BidiRow) visual_selection_bounds(sel_start u16, sel_end u16) [2]u16 {
	if !self.active || self.l2v.len == 0 {
		return [sel_start, sel_end]!
	}
	lo := int(sel_start)
	mut hi := int(sel_end)
	if lo >= self.l2v.len {
		return [sel_start, sel_end]!
	}
	if hi >= self.l2v.len {
		hi = self.l2v.len - 1
	}
	if lo > hi {
		return [sel_start, sel_end]!
	}
	mut min_vx := self.l2v[lo]
	mut max_vx := min_vx
	for lx in (lo + 1) .. (hi + 1) {
		vx := self.l2v[lx]
		if vx < min_vx {
			min_vx = vx
		}
		if vx > max_vx {
			max_vx = vx
		}
	}
	return [min_vx, max_vx]!
}

// clear resets the BidiRow back to inactive identity state while preserving
// backing slice capacities for reuse across frames.
pub fn (mut self BidiRow) clear() {
	self.active = false
	self.base_level = 0
	if self.levels.len > 0 {
		self.levels.clear()
	}
	if self.v2l.len > 0 {
		self.v2l.clear()
	}
	if self.l2v.len > 0 {
		self.l2v.clear()
	}
}

// bidi_codepoint_may_reorder returns true if `cp` can introduce RTL directionality
// or explicit BiDi control state. Any codepoint below U+0590 (all ASCII, Latin,
// Greek, Cyrillic, Armenian) immediately returns false in a single branch.
@[inline; noalloc]
pub fn bidi_codepoint_may_reorder(cp u32) bool {
	if cp < 0x0590 {
		return false
	}
	// Hebrew, Arabic, Syriac, Arabic Supplement, Thaana, NKo, Samaritan,
	// Mandaic, Syriac Supplement, Arabic Extended-B, Arabic Extended-A.
	if cp <= 0x08ff {
		return true
	}
	// BiDi marks, embeddings, overrides, and isolates.
	if cp == 0x200e || cp == 0x200f || (cp >= 0x202a && cp <= 0x202e)
		|| (cp >= 0x2066 && cp <= 0x2069) {
		return true
	}
	// Alphabetic Presentation Forms (Hebrew), Arabic Presentation Forms-A & -B.
	if (cp >= 0xfb1d && cp <= 0xfdff) || (cp >= 0xfe70 && cp <= 0xfeff) {
		return true
	}
	// SMP RTL scripts (Imperial Aramaic..Old Sogdian, Mende Kikakui..Adlam,
	// Indic Siyaq/Ottoman Siyaq/Arabic Mathematical Alphabetic Symbols).
	if (cp >= 0x10800 && cp <= 0x10fff) || (cp >= 0x1e800 && cp <= 0x1e95f)
		|| (cp >= 0x1ec70 && cp <= 0x1ecbf) || (cp >= 0x1ed00 && cp <= 0x1ed4f)
		|| (cp >= 0x1ee00 && cp <= 0x1eeff) {
		return true
	}
	return false
}

// bidi_row_may_reorder returns false with zero allocations when a terminal row
// is guaranteed pure LTR (no RTL characters or BiDi controls, and base level
// is not RTL).
@[direct_array_access; noalloc]
pub fn bidi_row_may_reorder(cells []RenderCell, base_level ?u8) bool {
	if bl := base_level {
		if (bl & 1) == 1 {
			return true
		}
	}
	for i in 0 .. cells.len {
		cell := &cells[i]
		cp := cell.raw.codepoint()
		if cp >= 0x0590 && bidi_codepoint_may_reorder(cp) {
			return true
		}
		if cell.raw.content_tag == .codepoint_grapheme {
			for gcp in cell.grapheme {
				if gcp >= 0x0590 && bidi_codepoint_may_reorder(gcp) {
					return true
				}
			}
		}
	}
	return false
}

// bidi_class returns the UAX #9 bidirectional character class for `cp`.
pub fn bidi_class(cp u32) BidiClass {
	// ASCII fast path (0x00..0x7F).
	if cp < 0x80 {
		if (cp >= `A` && cp <= `Z`) || (cp >= `a` && cp <= `z`) {
			return .l
		}
		if cp >= `0` && cp <= `9` {
			return .en
		}
		return match cp {
			0x09, 0x0b, 0x1f { .s }
			0x0a, 0x0d, 0x1c, 0x1d, 0x1e { .b }
			0x0c, 0x20 { .ws }
			`+`, `-` { .es }
			`#`, `$`, `%` { .et }
			`,`, `.`, `/`, `:` { .cs }
			0x00...0x08, 0x0e...0x1b, 0x7f { .bn }
			else { .on }
		}
	}
	// Explicit BiDi formatting & isolate controls.
	match cp {
		0x061c { return .al } // Arabic Letter Mark
		0x200e { return .l } // LRM
		0x200f { return .r } // RLM
		0x202a { return .lre }
		0x202b { return .rle }
		0x202c { return .pdf }
		0x202d { return .lro }
		0x202e { return .rlo }
		0x2066 { return .lri }
		0x2067 { return .rli }
		0x2068 { return .fsi }
		0x2069 { return .pdi }
		0x2028 { return .ws } // Line Separator
		0x2029, 0x0085 { return .b } // Paragraph Separator / NEL
		0x00a0, 0x202f { return .cs } // NBSP, Narrow NBSP
		0x1680, 0x2000...0x200a, 0x205f, 0x3000 { return .ws }
		0x200b...0x200d, 0x2060...0x2065, 0xfeff { return .bn }
		0x00a2...0x00a5, 0x00b0, 0x00b1, 0x0609, 0x060a, 0x066a, 0x2030...0x2034, 0x20a0...0x20cf,
		0x2212 { return .et }
		0x2044, 0xff0c, 0xff0e, 0xff0f, 0xff1a { return .cs }
		0xff0b, 0xff0d { return .es }
		0x0600...0x0605, 0x06dd, 0x0890, 0x0891, 0x08e2 { return .an }
		0x0660...0x0669, 0x066b, 0x066c { return .an } // Arabic-Indic digits & separators
		0x06f0...0x06f9 { return .en } // Extended Arabic-Indic (Persian/Urdu) digits
		0x00b2, 0x00b3, 0x00b9, 0x2070, 0x2074...0x2079, 0x2080...0x2089, 0xff10...0xff19 { return .en }
		else {}
	}
	// Nonspacing / combining marks (NSM).
	if (cp >= 0x0300 && cp <= 0x036f) || (cp >= 0x0483 && cp <= 0x0489)
		|| (cp >= 0x0591 && cp <= 0x05bd) || cp == 0x05bf || (cp >= 0x05c1 && cp <= 0x05c2)
		|| (cp >= 0x05c4 && cp <= 0x05c5) || cp == 0x05c7
		|| (cp >= 0x0610 && cp <= 0x061a) || (cp >= 0x064b && cp <= 0x065f) || cp == 0x0670
		|| (cp >= 0x06d6 && cp <= 0x06dc) || (cp >= 0x06df && cp <= 0x06e4)
		|| (cp >= 0x06e7 && cp <= 0x06e8) || (cp >= 0x06ea && cp <= 0x06ed)
		|| cp == 0x0711 || (cp >= 0x0730 && cp <= 0x074a) || (cp >= 0x07a6 && cp <= 0x07b0)
		|| (cp >= 0x07eb && cp <= 0x07f3) || cp == 0x07fd
		|| (cp >= 0x0816 && cp <= 0x0819) || (cp >= 0x081b && cp <= 0x0823)
		|| (cp >= 0x0825 && cp <= 0x0827) || (cp >= 0x0829 && cp <= 0x082d)
		|| (cp >= 0x0859 && cp <= 0x085b) || (cp >= 0x0898 && cp <= 0x089f)
		|| (cp >= 0x08ca && cp <= 0x08e1) || (cp >= 0x08e3 && cp <= 0x08ff)
		|| (cp >= 0x20d0 && cp <= 0x20ff) || (cp >= 0xfe00 && cp <= 0xfe0f)
		|| (cp >= 0xfe20 && cp <= 0xfe2f) || (cp >= 0xe0100 && cp <= 0xe01ef) {
		return .nsm
	}
	// Hebrew (R).
	if (cp >= 0x0590 && cp <= 0x05ff) || (cp >= 0xfb1d && cp <= 0xfb4f) {
		if cp == 0xfb29 {
			return .es
		}
		return .r
	}
	// Arabic, Syriac, Arabic Supplement, Arabic Extended-B/A, Presentation Forms (AL).
	if (cp >= 0x0606 && cp <= 0x0608) || cp == 0x060b || cp == 0x060d
		|| (cp >= 0x061b && cp <= 0x064a) || (cp >= 0x066d && cp <= 0x06ef)
		|| (cp >= 0x06fa && cp <= 0x077f) || (cp >= 0x0860 && cp <= 0x088f)
		|| (cp >= 0x0892 && cp <= 0x08c9) || (cp >= 0xfb50 && cp <= 0xfdff)
		|| (cp >= 0xfe70 && cp <= 0xfefe) {
		// Arabic punctuation that is ON
		if cp == 0x060e || cp == 0x060f || cp == 0x06de || cp == 0x06e9 || cp == 0xfd3e || cp == 0xfd3f {
			return .on
		}
		return .al
	}
	// Thaana (AL).
	if cp >= 0x0780 && cp <= 0x07bf {
		return .al
	}
	// NKo, Samaritan, Mandaic (R).
	if cp >= 0x07c0 && cp <= 0x085f {
		if cp == 0x07f6 || cp == 0x07f7 || cp == 0x07f8 || cp == 0x07f9 {
			return .on
		}
		return .r
	}
	// SMP RTL blocks.
	if (cp >= 0x10800 && cp <= 0x10fff) || (cp >= 0x1e800 && cp <= 0x1e95f)
		|| (cp >= 0x1ec70 && cp <= 0x1ecbf) {
		return .r
	}
	if (cp >= 0x1ed00 && cp <= 0x1ed4f) || (cp >= 0x1ee00 && cp <= 0x1eeff) {
		return .al
	}
	// Common neutral ranges (general punctuation, symbols, box drawing, emoji).
	if (cp >= 0x2000 && cp <= 0x2bff) || (cp >= 0x2e00 && cp <= 0x2e7f)
		|| (cp >= 0x3001 && cp <= 0x3004) || (cp >= 0x3008 && cp <= 0x3020)
		|| cp == 0x3030 || cp == 0x303d || cp == 0xfe30 || (cp >= 0xfe31 && cp <= 0xfe6f)
		|| (cp >= 0xff01 && cp <= 0xff0f) || (cp >= 0xff1a && cp <= 0xff20)
		|| (cp >= 0xff3b && cp <= 0xff40) || (cp >= 0xff5b && cp <= 0xff65)
		|| (cp >= 0x1f000 && cp <= 0x1ffff) {
		return .on
	}
	// Strong LTR scripts (Latin, Greek, Cyrillic, Armenian, Indic, SE Asian,
	// CJK, Hangul, Hiragana/Katakana, Fullwidth Latin).
	if (cp >= 0x00c0 && cp <= 0x058f) || (cp >= 0x0900 && cp <= 0x1fff)
		|| (cp >= 0x2c00 && cp <= 0x2dff) || (cp >= 0x3040 && cp <= 0xd7af)
		|| (cp >= 0xf900 && cp <= 0xfb1c) || (cp >= 0xff21 && cp <= 0xff3a)
		|| (cp >= 0xff41 && cp <= 0xff5a) || (cp >= 0xff66 && cp <= 0xffdc)
		|| (cp >= 0x20000 && cp <= 0x3ffff) {
		return .l
	}
	return .on
}

// bidi_mirror returns the Bidi_Mirrored glyph partner for `cp` (UAX #9 L4),
// or `cp` itself when it is not a mirrored character.
pub fn bidi_mirror(cp u32) u32 {
	return match cp {
		`(` { u32(`)`) }
		`)` { u32(`(`) }
		`<` { u32(`>`) }
		`>` { u32(`<`) }
		`[` { u32(`]`) }
		`]` { u32(`[`) }
		`{` { u32(`}`) }
		`}` { u32(`{`) }
		0x00ab { 0x00bb } // « »
		0x00bb { 0x00ab }
		0x2039 { 0x203a } // ‹ ›
		0x203a { 0x2039 }
		0x2045 { 0x2046 } // ⁅ ⁆
		0x2046 { 0x2045 }
		0x207d { 0x207e } // ⁽ ⁾
		0x207e { 0x207d }
		0x208d { 0x208e } // ₍ ₎
		0x208e { 0x208d }
		0x2308 { 0x2309 } // ⌈ ⌉
		0x2309 { 0x2308 }
		0x230a { 0x230b } // ⌊ ⌋
		0x230b { 0x230a }
		0x2329 { 0x232a } // 〈 〉
		0x232a { 0x2329 }
		0x2768 { 0x2769 } // ❨ ❩
		0x2769 { 0x2768 }
		0x276a { 0x276b } // ❪ ❫
		0x276b { 0x276a }
		0x276c { 0x276d } // ❬ ❭
		0x276d { 0x276c }
		0x276e { 0x276f } // ❮ ❯
		0x276f { 0x276e }
		0x2770 { 0x2771 } // ❰ ❱
		0x2771 { 0x2770 }
		0x2772 { 0x2773 } // ❲ ❳
		0x2773 { 0x2772 }
		0x2774 { 0x2775 } // ❴ ❵
		0x2775 { 0x2774 }
		0x27e6 { 0x27e7 } // ⟦ ⟧
		0x27e7 { 0x27e6 }
		0x27e8 { 0x27e9 } // ⟨ ⟩
		0x27e9 { 0x27e8 }
		0x27ea { 0x27eb } // ⟪ ⟫
		0x27eb { 0x27ea }
		0x2983 { 0x2984 } // ⦃ ⦄
		0x2984 { 0x2983 }
		0x2985 { 0x2986 } // ⦅ ⦆
		0x2986 { 0x2985 }
		0xfd3e { 0xfd3f } // ﴾ ﴿ (ornate parentheses)
		0xfd3f { 0xfd3e }
		0xff08 { 0xff09 } // （ ）
		0xff09 { 0xff08 }
		0xff1c { 0xff1e } // ＜ ＞
		0xff1e { 0xff1c }
		0xff3b { 0xff3d } // ［ ］
		0xff3d { 0xff3b }
		0xff5b { 0xff5d } // ｛ ｝
		0xff5d { 0xff5b }
		0xff5f { 0xff60 } // ｟ ｠
		0xff60 { 0xff5f }
		0xff62 { 0xff63 } // ｢ ｣
		0xff63 { 0xff62 }
		else { cp }
	}
}

// bidi_paired_bracket classifies paired brackets for UAX #9 rule N0 (BD16).
// Returns (partner_cp, is_open, is_close).
fn bidi_paired_bracket(cp u32) (u32, bool, bool) {
	return match cp {
		`(` { u32(`)`), true, false }
		`)` { u32(`(`), false, true }
		`[` { u32(`]`), true, false }
		`]` { u32(`[`), false, true }
		`{` { u32(`}`), true, false }
		`}` { u32(`{`), false, true }
		0x2045 { 0x2046, true, false }
		0x2046 { 0x2045, false, true }
		0x207d { 0x207e, true, false }
		0x207e { 0x207d, false, true }
		0x208d { 0x208e, true, false }
		0x208e { 0x208d, false, true }
		0x2308 { 0x2309, true, false }
		0x2309 { 0x2308, false, true }
		0x230a { 0x230b, true, false }
		0x230b { 0x230a, false, true }
		0x2329 { 0x232a, true, false }
		0x232a { 0x2329, false, true }
		0x27e6 { 0x27e7, true, false }
		0x27e7 { 0x27e6, false, true }
		0x27e8 { 0x27e9, true, false }
		0x27e9 { 0x27e8, false, true }
		0x27ea { 0x27eb, true, false }
		0x27eb { 0x27ea, false, true }
		0x2983 { 0x2984, true, false }
		0x2984 { 0x2983, false, true }
		0x2985 { 0x2986, true, false }
		0x2986 { 0x2985, false, true }
		0x3008 { 0x3009, true, false }
		0x3009 { 0x3008, false, true }
		0x300a { 0x300b, true, false }
		0x300b { 0x300a, false, true }
		0x300c { 0x300d, true, false }
		0x300d { 0x300c, false, true }
		0x300e { 0x300f, true, false }
		0x300f { 0x300e, false, true }
		0x3010 { 0x3011, true, false }
		0x3011 { 0x3010, false, true }
		0x3014 { 0x3015, true, false }
		0x3015 { 0x3014, false, true }
		0xff08 { 0xff09, true, false }
		0xff09 { 0xff08, false, true }
		0xff3b { 0xff3d, true, false }
		0xff3d { 0xff3b, false, true }
		0xff5b { 0xff5d, true, false }
		0xff5d { 0xff5b, false, true }
		0xff5f { 0xff60, true, false }
		0xff60 { 0xff5f, false, true }
		0xff62 { 0xff63, true, false }
		0xff63 { 0xff62, false, true }
		else { u32(0), false, false }
	}
}

// arabic_joining_type classifies Arabic script joining behavior for callers
// inspecting contextual shaping boundaries outside HarfBuzz.
pub fn arabic_joining_type(cp u32) ArabicJoiningType {
	if cp == 0x0640 || cp == 0x200d {
		return .join_causing
	}
	if cp == 0x200c {
		return .non_joining
	}
	if (cp >= 0x064b && cp <= 0x065f) || cp == 0x0670 || (cp >= 0x06d6 && cp <= 0x06dc)
		|| (cp >= 0x06df && cp <= 0x06e4) || (cp >= 0x06e7 && cp <= 0x06e8)
		|| (cp >= 0x06ea && cp <= 0x06ed) {
		return .transparent
	}
	// Right-joining base Arabic letters (alef, dal, thal, ra, zain, waw, etc.).
	match cp {
		0x0622...0x0625, 0x0627, 0x0629, 0x062f...0x0632, 0x0648, 0x0671...0x0673, 0x0675...0x0677,
		0x0688...0x0699, 0x06c0, 0x06c3...0x06cb, 0x06cd, 0x06cf, 0x06d2, 0x06d3, 0x06d5,
		0x06ee, 0x06ef {
			return .right_joining
		}
		else {}
	}
	// Dual-joining base Arabic letters.
	if cp == 0x0620 || cp == 0x0626 || cp == 0x0628 || (cp >= 0x062a && cp <= 0x062e)
		|| (cp >= 0x0633 && cp <= 0x063f) || (cp >= 0x0641 && cp <= 0x0647)
		|| (cp >= 0x0649 && cp <= 0x064a) || (cp >= 0x066e && cp <= 0x066f)
		|| (cp >= 0x0678 && cp <= 0x0687) || (cp >= 0x069a && cp <= 0x06bf)
		|| cp == 0x06c1 || cp == 0x06c2 || cp == 0x06cc || cp == 0x06ce
		|| cp == 0x06d0 || cp == 0x06d1 || (cp >= 0x06fa && cp <= 0x06fc) || cp == 0x06ff {
		return .dual_joining
	}
	return .non_joining
}

// ============================================================
// UAX #9 Resolution Engine
// ============================================================

const bidi_max_depth = 125
const bidi_max_bracket_depth = 63

enum BidiOverride as u8 {
	neutral
	ltr
	rtl
}

struct BidiStackEntry {
	level          u8
	override_state BidiOverride
	isolate        bool
}

struct BidiBracketOpen {
	seq_pos    int
	partner_cp u32
}

struct BidiBracketPair {
	open_pos  int
	close_pos int
}

struct BidiIsolateRun {
	indices []int
	sos     BidiClass
	eos     BidiClass
}

@[inline]
fn is_isolate_initiator(cls BidiClass) bool {
	return cls == .lri || cls == .rli || cls == .fsi
}

@[inline]
fn is_removed_by_x9(cls BidiClass) bool {
	return cls == .rle || cls == .lre || cls == .rlo || cls == .lro || cls == .pdf || cls == .bn
}

@[inline]
fn dir_from_level(level u8) BidiClass {
	return if (level & 1) == 1 { BidiClass.r } else { BidiClass.l }
}

@[inline]
fn is_strong_ni_boundary(cls BidiClass) bool {
	return cls == .l || cls == .r || cls == .en || cls == .an
}

@[inline]
fn strong_for_ni(cls BidiClass) BidiClass {
	return if cls == .l { BidiClass.l } else { BidiClass.r }
}

// match_pdi returns the index of the PDI matching the isolate initiator at `start`,
// or `classes.len` if unmatched.
fn match_pdi(classes []BidiClass, start int) int {
	mut depth := 1
	for i := start + 1; i < classes.len; i++ {
		if is_isolate_initiator(classes[i]) {
			depth++
		} else if classes[i] == .pdi {
			depth--
			if depth == 0 {
				return i
			}
		}
	}
	return classes.len
}

// paragraph_level computes the UAX #9 P2/P3 base embedding level over [start, end),
// skipping nested isolate spans per BD9 / P2.
fn paragraph_level(classes []BidiClass, start int, end int) u8 {
	mut i := start
	for i < end {
		cls := classes[i]
		if is_isolate_initiator(cls) {
			pdi := match_pdi(classes, i)
			if pdi >= end {
				break
			}
			i = pdi + 1
			continue
		}
		match cls {
			.l { return 0 }
			.r, .al { return 1 }
			else {}
		}
		i++
	}
	return 0
}

fn next_even_level(level u8) u8 {
	return if (level & 1) == 0 { level + 2 } else { level + 1 }
}

fn next_odd_level(level u8) u8 {
	return if (level & 1) == 0 { level + 1 } else { level + 2 }
}

// resolve_bidi_codepoints runs UAX #9 on a slice of codepoints.
pub fn resolve_bidi_codepoints(cps []u32, base_level ?u8) BidiRow {
	mut out := BidiRow{}
	if cps.len == 0 {
		return out
	}
	mut may_reorder := if bl := base_level { (bl & 1) == 1 } else { false }
	if !may_reorder {
		for cp in cps {
			if cp >= 0x0590 && bidi_codepoint_may_reorder(cp) {
				may_reorder = true
				break
			}
		}
	}
	if !may_reorder {
		return out
	}
	mut classes := []BidiClass{len: cps.len}
	for i, cp in cps {
		classes[i] = bidi_class(cp)
	}
	mut is_wide_tail := []bool{}
	resolve_bidi_internal(cps, classes, is_wide_tail, base_level, mut out)
	return out
}

// resolve_bidi_page_cells runs UAX #9 directly on a page row's CellData slice
// (used by mouse hit-testing and embedders without constructing RenderCells).
// Pure LTR rows return an inactive BidiRow with zero heap allocations.
@[direct_array_access]
pub fn resolve_bidi_page_cells(cells []CellData, base_level ?u8) BidiRow {
	mut out := BidiRow{}
	if cells.len == 0 {
		return out
	}
	mut may_reorder := if bl := base_level { (bl & 1) == 1 } else { false }
	if !may_reorder {
		for i in 0 .. cells.len {
			cp := cells[i].codepoint()
			if cp >= 0x0590 && bidi_codepoint_may_reorder(cp) {
				may_reorder = true
				break
			}
		}
	}
	if !may_reorder {
		return out
	}
	n := cells.len
	// Trim trailing unprinted cells (codepoint 0) so empty terminal padding does
	// not right-justify short RTL lines to the far edge of wide viewports.
	// Explicit space characters (U+0020) are preserved and follow UAX #9 L1.
	mut content_len := n
	for content_len > 0 && cells[content_len - 1].codepoint() == 0
		&& cells[content_len - 1].wide != .spacer_tail {
		content_len--
	}
	if content_len == 0 {
		return out
	}
	mut cps := []u32{len: content_len}
	mut classes := []BidiClass{len: content_len}
	mut has_wide := false
	for i in 0 .. content_len {
		if cells[i].wide == .spacer_tail {
			has_wide = true
		}
		cp := cells[i].codepoint()
		if cp == 0 {
			cps[i] = u32(` `)
			classes[i] = .ws
		} else {
			cps[i] = cp
			classes[i] = bidi_class(cp)
		}
	}
	mut is_wide_tail := []bool{}
	if has_wide {
		is_wide_tail = []bool{len: content_len}
		for i in 1 .. content_len {
			if cells[i].wide == .spacer_tail {
				is_wide_tail[i] = true
				cps[i] = cps[i - 1]
				classes[i] = classes[i - 1]
			}
		}
	}
	resolve_bidi_internal(cps, classes, is_wide_tail, base_level, mut out)
	pad_bidi_row_identity(mut out, n)
	return out
}

// resolve_bidi_cells runs UAX #9 on a terminal RenderRow's cell slice.
// Pure LTR rows with no explicit RTL base direction return immediately with
// zero heap allocations and `out.active == false`.
pub fn resolve_bidi_cells(cells []RenderCell, base_level ?u8, mut out BidiRow) {
	if cells.len == 0 || !bidi_row_may_reorder(cells, base_level) {
		out.clear()
		return
	}
	n := cells.len
	// Trim trailing unprinted cells (codepoint 0) so empty terminal padding does
	// not right-justify short RTL lines to the far edge of wide viewports.
	// Explicit space characters (U+0020) are preserved and follow UAX #9 L1.
	mut content_len := n
	for content_len > 0 && cells[content_len - 1].raw.codepoint() == 0
		&& cells[content_len - 1].raw.wide != .spacer_tail {
		content_len--
	}
	if content_len == 0 {
		out.clear()
		return
	}
	mut cps := []u32{len: content_len}
	mut classes := []BidiClass{len: content_len}
	mut has_wide := false
	for i in 0 .. content_len {
		cell := &cells[i]
		if cell.raw.wide == .spacer_tail {
			has_wide = true
		}
		cp := cell.raw.codepoint()
		// Treat interior empty terminal cells (codepoint 0) as whitespace.
		if cp == 0 {
			cps[i] = u32(` `)
			classes[i] = .ws
		} else {
			cps[i] = cp
			classes[i] = bidi_class(cp)
		}
	}
	mut is_wide_tail := []bool{}
	if has_wide {
		is_wide_tail = []bool{len: content_len}
		for i in 1 .. content_len {
			if cells[i].raw.wide == .spacer_tail {
				is_wide_tail[i] = true
				// Keep the spacer tail's directional class identical to its head
				// so both halves always receive the same embedding level.
				cps[i] = cps[i - 1]
				classes[i] = classes[i - 1]
			}
		}
	}
	resolve_bidi_internal(cps, classes, is_wide_tail, base_level, mut out)
	pad_bidi_row_identity(mut out, n)
}

fn pad_bidi_row_identity(mut out BidiRow, full_len int) {
	if !out.active || out.v2l.len >= full_len {
		return
	}
	for idx := out.v2l.len; idx < full_len; idx++ {
		out.v2l << u16(idx)
		out.l2v << u16(idx)
		out.levels << u8(0)
	}
}

fn resolve_bidi_internal(cps []u32, orig_classes []BidiClass, is_wide_tail []bool, explicit_base ?u8, mut out BidiRow) {
	n := cps.len
	if n == 0 {
		out.clear()
		return
	}

	// Rules P2 / P3: resolve paragraph embedding level.
	p_level := explicit_base or { paragraph_level(orig_classes, 0, n) }
	out.base_level = p_level

	mut types := orig_classes.clone()
	if out.levels.len != n {
		out.levels = []u8{len: n}
	}
	if out.v2l.len != n {
		out.v2l = []u16{len: n}
	}
	if out.l2v.len != n {
		out.l2v = []u16{len: n}
	}

	// Rules X1 - X8: explicit embeddings, overrides, and isolates.
	mut stack := []BidiStackEntry{cap: 16}
	stack << BidiStackEntry{
		level:          p_level
		override_state: .neutral
		isolate:        false
	}
	mut overflow_isolate_count := 0
	mut overflow_embedding_count := 0
	mut valid_isolate_count := 0
	mut matching_pdi := []int{len: n, init: -1}

	for i in 0 .. n {
		cls := orig_classes[i]
		top := stack[stack.len - 1]
		match cls {
			.rle, .lre, .rlo, .lro {
				// X2 - X5
				is_rtl := cls == .rle || cls == .rlo
				new_level := if is_rtl { next_odd_level(top.level) } else { next_even_level(top.level) }
				if new_level <= bidi_max_depth && overflow_isolate_count == 0
					&& overflow_embedding_count == 0 {
					ovr := match cls {
						.rlo { BidiOverride.rtl }
						.lro { BidiOverride.ltr }
						else { BidiOverride.neutral }
					}
					stack << BidiStackEntry{
						level:          new_level
						override_state: ovr
						isolate:        false
					}
				} else if overflow_isolate_count == 0 {
					overflow_embedding_count++
				}
				out.levels[i] = top.level
				types[i] = .bn
			}
			.rli, .lri, .fsi {
				// X5a - X5c
				pdi := match_pdi(orig_classes, i)
				if pdi < n {
					matching_pdi[i] = pdi
				}
				mut eff_rtl := cls == .rli
				if cls == .fsi {
					eff_rtl = paragraph_level(orig_classes, i + 1, pdi) == 1
				}
				out.levels[i] = top.level
				if top.override_state == .ltr {
					types[i] = .l
				} else if top.override_state == .rtl {
					types[i] = .r
				}
				new_level := if eff_rtl { next_odd_level(top.level) } else { next_even_level(top.level) }
				if new_level <= bidi_max_depth && overflow_isolate_count == 0
					&& overflow_embedding_count == 0 {
					valid_isolate_count++
					stack << BidiStackEntry{
						level:          new_level
						override_state: .neutral
						isolate:        true
					}
				} else {
					overflow_isolate_count++
				}
			}
			.pdi {
				// X6a
				if overflow_isolate_count > 0 {
					overflow_isolate_count--
				} else if valid_isolate_count > 0 {
					overflow_embedding_count = 0
					for stack.len > 1 && !stack[stack.len - 1].isolate {
						stack.pop()
					}
					if stack.len > 1 {
						stack.pop()
					}
					valid_isolate_count--
				}
				cur := stack[stack.len - 1]
				out.levels[i] = cur.level
				if cur.override_state == .ltr {
					types[i] = .l
				} else if cur.override_state == .rtl {
					types[i] = .r
				}
			}
			.pdf {
				// X7
				if overflow_isolate_count == 0 {
					if overflow_embedding_count > 0 {
						overflow_embedding_count--
					} else if stack.len > 1 && !stack[stack.len - 1].isolate {
						stack.pop()
					}
				}
				out.levels[i] = stack[stack.len - 1].level
				types[i] = .bn
			}
			.b {
				// X8
				out.levels[i] = p_level
			}
			else {
				// X6
				out.levels[i] = top.level
				if top.override_state == .ltr {
					types[i] = .l
				} else if top.override_state == .rtl {
					types[i] = .r
				}
			}
		}
	}

	// Rule X10: build level runs and group into isolating run sequences.
	mut runs := build_isolating_run_sequences(types, out.levels, p_level, matching_pdi)

	// Apply W1-W7, N0, N1-N2, I1-I2 per isolating run sequence.
	for run in runs {
		resolve_isolating_run(run, cps, mut types, mut out.levels)
	}

	// Keep wide spacer tails synced with their heads before L1/L2.
	if is_wide_tail.len == n {
		for i in 1 .. n {
			if is_wide_tail[i] {
				out.levels[i] = out.levels[i - 1]
			}
		}
	}

	// Rule L1: reset segment/paragraph separators and trailing whitespace/format
	// characters to the paragraph embedding level.
	mut i := 0
	for i < n {
		cls := orig_classes[i]
		if cls == .s || cls == .b {
			out.levels[i] = p_level
			mut j := i - 1
			for j >= 0 && is_l1_resettable(orig_classes[j]) {
				out.levels[j] = p_level
				j--
			}
		}
		i++
	}
	mut tail := n - 1
	for tail >= 0 && is_l1_resettable(orig_classes[tail]) {
		out.levels[tail] = p_level
		tail--
	}

	// Initialize identity v2l mapping.
	mut max_level := u8(0)
	mut lowest_odd := u8(255)
	for idx in 0 .. n {
		out.v2l[idx] = u16(idx)
		lv := out.levels[idx]
		if lv > max_level {
			max_level = lv
		}
		if (lv & 1) == 1 && lv < lowest_odd {
			lowest_odd = lv
		}
	}

	// Rule L2: reverse contiguous sequences from max_level down to lowest_odd.
	if lowest_odd <= max_level {
		mut lv := max_level
		for {
			mut start := 0
			for start < n {
				if out.levels[out.v2l[start]] < lv {
					start++
					continue
				}
				mut end := start + 1
				for end < n && out.levels[out.v2l[end]] >= lv {
					end++
				}
				reverse_u16_slice(mut out.v2l, start, end)
				start = end
			}
			if lv == lowest_odd {
				break
			}
			lv--
		}
	}

	// Keep wide character (head, tail) cell pairs in visual left-to-right order
	// after L2 reversal so a 2-cell glyph is never split or flipped.
	if is_wide_tail.len == n {
		for idx in 0 .. n - 1 {
			a := int(out.v2l[idx])
			b := int(out.v2l[idx + 1])
			if is_wide_tail[a] && b == a - 1 {
				out.v2l[idx] = u16(b)
				out.v2l[idx + 1] = u16(a)
			}
		}
	}

	// Build inverse l2v map.
	for vx in 0 .. n {
		lx := int(out.v2l[vx])
		out.l2v[lx] = u16(vx)
	}
	out.active = true
}

@[inline]
fn is_l1_resettable(cls BidiClass) bool {
	return cls == .ws || is_isolate_initiator(cls) || cls == .pdi || is_removed_by_x9(cls)
}

@[inline]
fn reverse_u16_slice(mut s []u16, start int, end int) {
	mut l := start
	mut r := end - 1
	for l < r {
		tmp := s[l]
		s[l] = s[r]
		s[r] = tmp
		l++
		r--
	}
}

struct LevelRun {
	start int
	end   int // exclusive
	level u8
}

fn build_isolating_run_sequences(types []BidiClass, levels []u8, p_level u8, matching_pdi []int) []BidiIsolateRun {
	n := types.len
	// Collect contiguous level runs of non-X9 characters.
	mut level_runs := []LevelRun{}
	mut run_start := -1
	mut run_level := u8(0)
	for i in 0 .. n {
		if is_removed_by_x9(types[i]) {
			continue
		}
		if run_start < 0 {
			run_start = i
			run_level = levels[i]
		} else if levels[i] != run_level {
			level_runs << LevelRun{
				start: run_start
				end:   i
				level: run_level
			}
			run_start = i
			run_level = levels[i]
		}
	}
	if run_start >= 0 {
		level_runs << LevelRun{
			start: run_start
			end:   n
			level: run_level
		}
	}
	if level_runs.len == 0 {
		return []BidiIsolateRun{}
	}

	// Map each character index to its owning level run index.
	mut char_to_run := []int{len: n, init: -1}
	for r_idx, lr in level_runs {
		for i := lr.start; i < lr.end; i++ {
			if !is_removed_by_x9(types[i]) {
				char_to_run[i] = r_idx
			}
		}
	}

	// Chain level runs connected by matching isolate initiator <-> PDI pairs.
	mut next_run := []int{len: level_runs.len, init: -1}
	mut has_prev := []bool{len: level_runs.len}
	for r_idx, lr in level_runs {
		// Find last non-X9 index in this level run.
		mut last := lr.end - 1
		for last >= lr.start && is_removed_by_x9(types[last]) {
			last--
		}
		if last >= lr.start && is_isolate_initiator(types[last]) {
			pdi := matching_pdi[last]
			if pdi >= 0 && pdi < n {
				target := char_to_run[pdi]
				if target >= 0 && target != r_idx {
					next_run[r_idx] = target
					has_prev[target] = true
				}
			}
		}
	}

	mut result := []BidiIsolateRun{}
	for r_idx in 0 .. level_runs.len {
		if has_prev[r_idx] {
			continue
		}
		first_lr := level_runs[r_idx]
		mut indices := []int{}
		mut cur := r_idx
		mut last_lr := first_lr
		for cur >= 0 {
			lr := level_runs[cur]
			last_lr = lr
			for i := lr.start; i < lr.end; i++ {
				if !is_removed_by_x9(types[i]) {
					indices << i
				}
			}
			cur = next_run[cur]
		}
		if indices.len == 0 {
			continue
		}
		// Compute sos from preceding non-X9 character (or p_level).
		mut prev_level := p_level
		for j := first_lr.start - 1; j >= 0; j-- {
			if !is_removed_by_x9(types[j]) && types[j] != .b {
				prev_level = levels[j]
				break
			}
		}
		// Compute eos from following non-X9 character (or p_level), unless
		// the sequence ends with an unmatched isolate initiator.
		mut next_level := p_level
		last_char := indices[indices.len - 1]
		if !is_isolate_initiator(types[last_char]) || matching_pdi[last_char] >= 0 {
			for j := last_lr.end; j < n; j++ {
				if !is_removed_by_x9(types[j]) && types[j] != .b {
					next_level = levels[j]
					break
				}
			}
		}
		sos_level := if first_lr.level > prev_level { first_lr.level } else { prev_level }
		eos_level := if last_lr.level > next_level { last_lr.level } else { next_level }
		result << BidiIsolateRun{
			indices: indices
			sos:     dir_from_level(sos_level)
			eos:     dir_from_level(eos_level)
		}
	}
	return result
}

fn resolve_isolating_run(run BidiIsolateRun, cps []u32, mut types []BidiClass, mut levels []u8) {
	len := run.indices.len
	if len == 0 {
		return
	}
	base_level := levels[run.indices[0]]
	embed_dir := dir_from_level(base_level)
	opp_dir := if embed_dir == .l { BidiClass.r } else { BidiClass.l }

	// W1: resolve NSM.
	mut prev := run.sos
	for i in 0 .. len {
		idx := run.indices[i]
		cls := types[idx]
		if cls == .nsm {
			types[idx] = prev
		} else {
			prev = if is_isolate_initiator(cls) || cls == .pdi { BidiClass.on } else { cls }
		}
	}

	// W2: EN -> AN when last strong type is AL.
	mut last_strong := run.sos
	for i in 0 .. len {
		idx := run.indices[i]
		cls := types[idx]
		if cls == .l || cls == .r || cls == .al {
			last_strong = cls
		} else if cls == .en && last_strong == .al {
			types[idx] = .an
		}
	}

	// W3: AL -> R.
	for i in 0 .. len {
		idx := run.indices[i]
		if types[idx] == .al {
			types[idx] = .r
		}
	}

	// W4: single ES between ENs, or single CS between ENs or ANs.
	for i := 1; i + 1 < len; i++ {
		idx := run.indices[i]
		prev_cls := types[run.indices[i - 1]]
		next_cls := types[run.indices[i + 1]]
		if types[idx] == .es && prev_cls == .en && next_cls == .en {
			types[idx] = .en
		} else if types[idx] == .cs {
			if prev_cls == .en && next_cls == .en {
				types[idx] = .en
			} else if prev_cls == .an && next_cls == .an {
				types[idx] = .an
			}
		}
	}

	// W5: sequences of ET adjacent to EN -> EN.
	mut i := 0
	for i < len {
		if types[run.indices[i]] != .et {
			i++
			continue
		}
		mut end := i + 1
		for end < len && types[run.indices[end]] == .et {
			end++
		}
		adj_left := i > 0 && types[run.indices[i - 1]] == .en
		adj_right := end < len && types[run.indices[end]] == .en
		if adj_left || adj_right {
			for k := i; k < end; k++ {
				types[run.indices[k]] = .en
			}
		}
		i = end
	}

	// W6: remaining separators/terminators -> ON.
	for k in 0 .. len {
		idx := run.indices[k]
		if types[idx] == .es || types[idx] == .et || types[idx] == .cs {
			types[idx] = .on
		}
	}

	// W7: EN -> L when preceding strong type is L.
	last_strong = run.sos
	for k in 0 .. len {
		idx := run.indices[k]
		cls := types[idx]
		if cls == .l || cls == .r {
			last_strong = cls
		} else if cls == .en && last_strong == .l {
			types[idx] = .l
		}
	}

	// N0: Paired Bracket Algorithm (BD16).
	resolve_paired_brackets(run, cps, embed_dir, opp_dir, mut types)

	// N1 & N2: Neutrals and isolates.
	i = 0
	for i < len {
		if !is_ni(types[run.indices[i]]) {
			i++
			continue
		}
		mut end := i + 1
		for end < len && is_ni(types[run.indices[end]]) {
			end++
		}
		left_cls := if i > 0 { types[run.indices[i - 1]] } else { run.sos }
		right_cls := if end < len { types[run.indices[end]] } else { run.eos }
		resolved := if is_strong_ni_boundary(left_cls) && is_strong_ni_boundary(right_cls)
			&& strong_for_ni(left_cls) == strong_for_ni(right_cls) {
			strong_for_ni(left_cls)
		} else {
			embed_dir
		}
		for k := i; k < end; k++ {
			types[run.indices[k]] = resolved
		}
		i = end
	}

	// I1 & I2: Implicit embedding levels.
	for k in 0 .. len {
		idx := run.indices[k]
		cls := types[idx]
		if (base_level & 1) == 0 {
			// I1 (even)
			if cls == .r {
				levels[idx] = base_level + 1
			} else if cls == .an || cls == .en {
				levels[idx] = base_level + 2
			}
		} else {
			// I2 (odd)
			if cls == .l || cls == .en || cls == .an {
				levels[idx] = base_level + 1
			}
		}
	}
}

@[inline]
fn is_ni(cls BidiClass) bool {
	return cls == .b || cls == .s || cls == .ws || cls == .on || cls == .fsi || cls == .lri
		|| cls == .rli || cls == .pdi
}

fn resolve_paired_brackets(run BidiIsolateRun, cps []u32, embed_dir BidiClass, opp_dir BidiClass, mut types []BidiClass) {
	len := run.indices.len
	mut open_stack := []BidiBracketOpen{cap: 16}
	mut pairs := []BidiBracketPair{}

	for pos in 0 .. len {
		idx := run.indices[pos]
		if types[idx] != .on {
			continue
		}
		cp := cps[idx]
		partner, is_open, is_close := bidi_paired_bracket(cp)
		if is_open {
			if open_stack.len >= bidi_max_bracket_depth {
				break
			}
			open_stack << BidiBracketOpen{
				seq_pos:    pos
				partner_cp: partner
			}
		} else if is_close {
			// Search stack top-down for matching open bracket.
			mut found := -1
			for s := open_stack.len - 1; s >= 0; s-- {
				if open_stack[s].partner_cp == cp {
					found = s
					break
				}
			}
			if found >= 0 {
				pairs << BidiBracketPair{
					open_pos:  open_stack[found].seq_pos
					close_pos: pos
				}
				open_stack.trim(found)
			}
		}
	}
	if pairs.len == 0 {
		return
	}
	// Sort pairs in ascending order of opening bracket position (BD16).
	for a := 1; a < pairs.len; a++ {
		key := pairs[a]
		mut b := a - 1
		for b >= 0 && pairs[b].open_pos > key.open_pos {
			pairs[b + 1] = pairs[b]
			b--
		}
		pairs[b + 1] = key
	}

	for pair in pairs {
		mut found_embed := false
		mut found_opp := false
		for p := pair.open_pos + 1; p < pair.close_pos; p++ {
			cls := types[run.indices[p]]
			strong := if cls == .l {
				BidiClass.l
			} else if cls == .r || cls == .en || cls == .an {
				BidiClass.r
			} else {
				continue
			}
			if strong == embed_dir {
				found_embed = true
				break
			}
			found_opp = true
		}
		mut resolved := BidiClass.on
		if found_embed {
			resolved = embed_dir
		} else if found_opp {
			mut ctx := run.sos
			for p := pair.open_pos - 1; p >= 0; p-- {
				cls := types[run.indices[p]]
				if cls == .l {
					ctx = .l
					break
				} else if cls == .r || cls == .en || cls == .an {
					ctx = .r
					break
				}
			}
			resolved = if ctx == opp_dir { opp_dir } else { embed_dir }
		}
		if resolved != .on {
			types[run.indices[pair.open_pos]] = resolved
			types[run.indices[pair.close_pos]] = resolved
		}
	}
}
