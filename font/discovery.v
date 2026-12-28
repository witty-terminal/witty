module font

// --- Original Ghostty Comments Start: src/font/discovery.zig
//
// Source: /Users/alexander/code/3rd/ghostty/src/font/discovery.zig
//
// Discover implementation for the compile options.
// Descriptor is used to search for fonts. The only required field
// is "family". The rest are ignored unless they're set to a non-zero
// value.
// Font family to search for. This can be a fully qualified font
// name such as "Fira Code", "monospace", "serif", etc. Memory is
// owned by the caller and should be freed when this descriptor
// is no longer in use. The discovery structs will never store the
// descriptor.
//
// On systems that use fontconfig (Linux), this can be a full
// fontconfig pattern, such as "Fira Code-14:bold".
// Specific font style to search for. This will filter the style
// string the font advertises. The "bold/italic" booleans later in this
// struct filter by the style trait the font has, not the string, so
// these can be used in conjunction or not.
// A codepoint that this font must be able to render.
// Font size in points that the font should support. For conversion
// to pixels, we will use 72 DPI for Mac and 96 DPI for everything else.
// (If pixel conversion is necessary, i.e. emoji fonts)
// True if we want to search specifically for a font that supports
// specific styles.
// Variation axes to apply to the font. This also impacts searching
// for fonts since fonts with the ability to set these variations
// will be preferred, but not guaranteed.
// Hash the descriptor with the given hasher.
// This is not correct, but we don't currently depend on the
// hash value being different based on decimal values of variations.
// Returns a hash code that can be used to uniquely identify this
// action.
// Deep copy of the struct. The given allocator is expected to
// be an arena allocator of some sort since the descriptor
// itself doesn't support fine-grained deallocation of fields.
// We can't do any errdefer cleanup in here. As documented we
// expect the allocator to be an arena so any errors should be
// cleaned up somewhere else.
// Convert to Fontconfig pattern to use for lookup. The pattern does
// not have defaults filled/substituted (Fontconfig thing) so callers
// must still do this.
// For fontconfig, we always add monospace in the pattern. Since
// fontconfig sorts by closeness to the pattern, this doesn't fully
// exclude non-monospace but helps prefer it.
// Convert to Core Text font descriptor to use for lookup or
// conversion to a specific font.
// Family
// Style
// Codepoint support
// Set our size attribute if set
// Build our traits. If we set any, then we store it in the attributes
// otherwise we do nothing. We determine this by setting up the packed
// struct, converting to an int, and checking if it is non-zero.
// Setting traits is a pain. We have to create a nested dictionary
// of the symbolic traits value, and set that in our attributes.
// safe to call multiple times and concurrently
// Discover fonts from a descriptor. This returns an iterator that can
// be used to build up the deferred fonts.
// Build our pattern that we'll search for
// Search
// Get the copied pattern from our fontset that has the
// attributes configured for rendering.
// Increment after we return
// Required for the "interface" but does nothing for CoreText.
// Discover fonts from a descriptor. This returns an iterator that can
// be used to build up the deferred fonts.
// Build our pattern that we'll search for
// Our descriptors have to be in an array
// Build our collection
// Sort our descriptors
// If we have a codepoint within the CJK unified ideographs block
// then we fallback to macOS to find a font that supports it because
// there isn't a better way manually with CoreText that I can find that
// properly takes into account system locale.
//
// References:
// - http://unicode.org/charts/PDF/U4E00.pdf
// - https://chromium.googlesource.com/chromium/src/+/main/third_party/blink/renderer/platform/fonts/LocaleInFonts.md#unified-han-ideographs
// This is silly but our discover iterator needs a slice so
// we allocate here. This isn't a performance bottleneck but
// this is something we can optimize very easily...
// If our normal discovery doesn't find anything and we have a specific
// codepoint, then fallback to using CTFontCreateForString to find a
// matching font CoreText wants to use. See:
// https://github.com/ghostty-org/ghostty/issues/2499
// Discover a font for a specific codepoint using the CoreText
// CTFontCreateForString API.
// If we have freetype, we can't use CoreText to find a font
// that supports a specific codepoint because we need to
// have a CoreText font to be able to do so.
// Get our original font. This is dependent on the requested style
// from the descriptor.
// In all the styles below, we try to match it but if we don't
// we always fall back to some other option. The order matters
// here.
// We need it in utf8 format
// We need a CFString
// Get our range length for CTFontCreateForString. It looks like
// the range uses UTF-16 codepoints and not UTF-32 codepoints.
// Get our font
// Do not allow the last resort font to go through. This is the
// last font used by CoreText if it can't find anything else and
// only contains replacement characters.
// If the name doesn't fit in our buffer, then it can't
// be the last resort font so we break out.
// If the name is "LastResort" then we don't want to use it.
// Get the descriptor
// We need to retain because once the list is freed it will
// release all its members.
// Higher score is "less" (earlier)
// We represent our sorting score as a packed struct so that we
// can compare scores numerically but build scores symbolically.
//
// Note that packed structs store their fields from least to most
// significant, so the fields here are defined in increasing order
// of precedence.
// Number of glyphs in the font, if two fonts have identical
// scores otherwise then we prefer the one with more glyphs.
//
// (Number of glyphs clamped at u16 intmax)
// A fuzzy match on the style string, less important than
// an exact match, and less important than trait matches.
// Whether the bold-ness of the font matches the descriptor.
// This is less important than italic because a font that's italic
// when it shouldn't be or not italic when it should be is a bigger
// problem (subjectively) than being the wrong weight.
// Whether the italic-ness of the font matches the descriptor.
// This is less important than an exact match on the style string
// because we want users to be allowed to override trait matching
// for the bold/italic/bold italic styles if they want.
// An exact (case-insensitive) match on the style string.
// Whether the font is monospace, this is more important than any of
// the other fields unless we're looking for a specific codepoint,
// in which case that is the most important thing.
// If we're looking for a codepoint, whether this font has it.
// We always load the font if we can since some things can only be
// inspected on the font itself. Fonts that can't be loaded score
// 0 automatically because we don't want a font we can't load.
// We prefer fonts with more glyphs, all else being equal.
// If we're searching for a codepoint, then we
// prioritize fonts that have that codepoint.
// Turn UTF-32 into UTF-16 for CT API
// Get our glyphs
// Get our symbolic traits for the descriptor so we can
// compare boolean attributes like bold, monospace, etc.
// We try to derived data from the font itself, which is generally
// more reliable than only using the symbolic traits for this.
// We start with initial guesses based on the symbolic traits,
// but refine these with more information if we can get it.
// Read the 'head' table out of the font data if it's available.
// Read the 'OS/2' table out of the font data if it's available.
// Check if we have variation axes in our descriptor, if we
// do then we can derive weight italic-ness or both from them.
// Copy the variation values for this instance of the font.
// if there are none then we just break out immediately.
// If we see the 'ital' value then we ignore 'slnt'.
// Default value
// Value in this font
// Somewhat subjective threshold, we consider fonts
// bold if they have a 'wght' set greater than 600.
// Arbitrary threshold of anything more than a 5
// degree clockwise slant is considered italic.
// Get the style string from the font.
// The first string in this slice will be used for the exact match,
// and for the fuzzy match, all matching substrings will increase
// the rank.
// If we don't have an explicitly desired style name, we base
// it on the bold and italic properties, this isn't ideal since
// fonts may use style names other than these, but it helps in
// some edge cases.
// Our "fuzzy match" score is 0 if the desired style isn't present
// in the string, otherwise we give higher priority for styles that
// have fewer characters not in the desired_styles list.
// Get our descriptor. We need to remove the character set
// limitation because we may have used that to filter but we
// don't want it anymore because it'll restrict the characters
// available.
// We create a copy, overwriting the character set attribute.
// Create our font. We need a size to initialize it so we use size
// 12 but we will alter the size later.
// Increment after we return
// The first result should have the codepoint. Later ones may not
// because fontconfig returns all fonts sorted.
// Should have other codepoints too
// The first result should have the codepoint. Later ones may not
// because fontconfig returns all fonts sorted.
// Should have other codepoints too
// !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!//
// FIXME: Disabled for now because SF Pro is not available in CI
//        The solution likely involves directly testing that the
//        `sortMatchingDescriptors` function sorts a bundled test
//        font correctly, instead of relying on the system fonts.
// !!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!//
// We try to get a Regular, Italic, Bold, & Bold Italic version of SF Pro,
// which should be installed on all Macs, and has many styles which makes
// it a good test, since there will be many results for each discovery.
// Regular
// Regular Italic
//
// NOTE: This makes sure that we don't accidentally prefer "Thin Italic",
//       which we previously did, because it has a shorter name.
// Bold
// Bold Italic
//
// --- Original Ghostty Comments End: src/font/discovery.zig

// Font discovery system for finding fonts on the system.
//
// Supports two backends:
//   - Fontconfig (Linux): uses libfontconfig for font matching
//   - CoreText (macOS): uses Apple's CoreText framework
//
// The primary type is Descriptor, which specifies search criteria.
// Discovery implementations use the descriptor to find and iterate
// over matching fonts.
//
// Translated from ghostty/src/font/discovery.zig

import fontconfig
import math
import os
import sync

// ============================================================
// Descriptor
// ============================================================

// Descriptor is used to search for fonts. The only required field
// is "family". The rest are ignored unless they're set to a non-zero
// value.
pub struct Descriptor {
pub mut:
	// Font family to search for. This can be a fully qualified font
	// name such as "Fira Code", "monospace", "serif", etc. Memory is
	// owned by the caller and should be freed when this descriptor
	// is no longer in use. The discovery structs will never store the
	// descriptor.
	//
	// On systems that use fontconfig (Linux), this can be a full
	// fontconfig pattern, such as "Fira Code-14:bold".
	family ?string

	// Specific font style to search for. This will filter the style
	// string the font advertises. The "bold/italic" booleans later in this
	// struct filter by the style trait the font has, not the string, so
	// these can be used in conjunction or not.
	style ?string

	// A codepoint that this font must be able to render.
	codepoint u32

	// Font size in points that the font should support. For conversion
	// to pixels, we will use 72 DPI for Mac and 96 DPI for everything else.
	// (If pixel conversion is necessary, i.e. emoji fonts)
	size f32

	// True if we want to search specifically for a font that supports
	// specific styles.
	bold      bool
	italic    bool
	monospace bool

	// Variation axes to apply to the font. This also impacts searching
	// for fonts since fonts with the ability to set these variations
	// will be preferred, but not guaranteed.
	variations []Variation
}

// hashcode returns a hash code that can be used to uniquely identify
// this descriptor.
pub fn (d &Descriptor) hashcode() u64 {
	mut hasher := SourceHash{}
	d.hash(mut hasher)
	return hasher.final()
}

// hash hashes every field in Ghostty's Descriptor.hash order.
pub fn (d &Descriptor) hash(mut hasher SourceHash) {
	hasher.put_optional_string(d.family)
	hasher.put_optional_string(d.style)
	hasher.put_u32(d.codepoint)
	hasher.put_f32(d.size)
	hasher.put_bool(d.bold)
	hasher.put_bool(d.italic)
	hasher.put_bool(d.monospace)
	hasher.put_u64(u64(d.variations.len))
	for variation in d.variations {
		hasher.put_u32(variation.id.value)

		// This intentionally matches Ghostty: decimal variation values are
		// truncated before hashing because callers don't depend on them.
		hasher.put_i64(i64(variation.value))
	}
}

// clone creates a deep copy of the descriptor.
// In V, strings are value types so this is straightforward.
pub fn (d &Descriptor) clone() Descriptor {
	return Descriptor{
		family: d.family
		style: d.style
		codepoint: d.codepoint
		size: d.size
		bold: d.bold
		italic: d.italic
		monospace: d.monospace
		variations: d.variations.clone()
	}
}

// to_fc_pattern converts the descriptor to a fontconfig pattern
// for font lookup. The pattern does not have defaults
// filled/substituted (fontconfig thing) so callers must still do this.
pub fn (d &Descriptor) to_fc_pattern() &fontconfig.Pattern {
	// Build the fontconfig pattern from our descriptor fields.
	pat := fontconfig.Pattern.create()
	if f := d.family {
		pat.add(.family, fontconfig.ValueString{ value: f }, false)
	}
	if s := d.style {
		pat.add(.style, fontconfig.ValueString{ value: s }, false)
	}
	if d.codepoint > 0 {
		cs := fontconfig.CharSet.create()
		defer { cs.destroy() }
		cs.add_char(d.codepoint)
		pat.add(.charset, fontconfig.ValueCharSet{ value: cs }, false)
	}
	if d.size > 0 {
		pat.add(
			.size,
			fontconfig.ValueInteger{ value: i32(math.round(d.size)) },
			false,
		)
	}
	if d.bold {
		pat.add(
			.weight,
			fontconfig.ValueInteger{ value: i32(fontconfig.Weight.bold) },
			false,
		)
	}
	if d.italic {
		pat.add(
			.slant,
			fontconfig.ValueInteger{ value: i32(fontconfig.Slant.italic) },
			false,
		)
	}

	// For fontconfig, we always add monospace in the pattern. Since
	// fontconfig sorts by closeness to the pattern, this doesn't fully
	// exclude non-monospace but helps prefer it.
	pat.add(
		.spacing,
		fontconfig.ValueInteger{ value: i32(fontconfig.Spacing.mono) },
		false,
	)

	return pat
}

// ============================================================
// FontconfigDiscovery
// ============================================================

// DeferredFaceValue is V's representation of Ghostty's fallible optional
// discovery result (`!?DeferredFace`).
pub struct DeferredFaceValue {
pub:
	has_value bool
	face      DeferredFace
}

struct CachedPrimaryEntry {
	sig        string
	path       string
	face_index i32
	family     string
	fullname   string
	mtime      i64
}

@[heap]
struct FontconfigDiscoveryState {
mut:
	fc_config            fontconfig.Config
	config_loaded        bool
	fonts_loaded         bool
	lock                 &sync.Mutex = unsafe { nil }
	disk_loaded          bool
	fallback_disk_loaded bool
	cache_sig            string
	primary_cache        map[u64]CachedPrimaryEntry
	fallback_cache       map[u64]CachedPrimaryEntry
}

// FontconfigDiscovery discovers fonts using the fontconfig library (Linux).
// Initialization defers loading the full font database until a fast-path
// primary cache miss or fallback catalog search requires it.
pub struct FontconfigDiscovery {
pub mut:
	fc_config fontconfig.Config
	state     &FontconfigDiscoveryState = unsafe { nil }
}

// init creates a new FontconfigDiscovery instance without eagerly scanning
// the full system font catalog.
pub fn FontconfigDiscovery.init() FontconfigDiscovery {
	return FontconfigDiscovery{
		state: &FontconfigDiscoveryState{
			lock:      sync.new_mutex()
			cache_sig: fontconfig_cache_signature()
		}
	}
}

// deinit releases resources.
pub fn (mut fd FontconfigDiscovery) deinit() {
	if fd.state != unsafe { nil } {
		if fd.state.config_loaded {
			fd.state.fc_config.destroy()
			fd.state.config_loaded = false
			fd.state.fonts_loaded = false
		}
		if fd.state.lock != unsafe { nil } {
			fd.state.lock.destroy()
			fd.state.lock = unsafe { nil }
		}
		fd.state = unsafe { nil }
	} else {
		fd.fc_config.destroy()
	}
	fd.fc_config = fontconfig.Config{}
}

fn (fd &FontconfigDiscovery) ensure_fonts_loaded() !fontconfig.Config {
	if fd.state == unsafe { nil } {
		return fd.fc_config
	}
	mut state := unsafe { fd.state }
	state.lock.lock()
	defer { state.lock.unlock() }
	if !state.config_loaded {
		state.fc_config = fontconfig.Config.reference_current()
		if isnil(state.fc_config.cval()) {
			return error('fontconfig: FcConfigReference failed')
		}
		state.config_loaded = true
		state.fonts_loaded = true
		unsafe {
			mut mutable_fd := &FontconfigDiscovery(fd)
			mutable_fd.fc_config = state.fc_config
		}
	}
	if !state.fonts_loaded {
		if !state.fc_config.build_fonts() {
			return error('fontconfig: FcConfigBuildFonts failed')
		}
		state.fonts_loaded = true
		unsafe {
			mut mutable_fd := &FontconfigDiscovery(fd)
			mutable_fd.fc_config = state.fc_config
		}
	}
	return state.fc_config
}

// discover_first resolves only the single best-matching font for desc using a
// validated primary cache first, falling back to FcFontMatch without sorting
// the entire font catalog.
pub fn (fd &FontconfigDiscovery) discover_first(desc Descriptor) !DeferredFaceValue {
	use_cache := desc.codepoint == 0 && fd.state != unsafe { nil }
		&& os.getenv('WITTY_DISABLE_FONT_CACHE') != '1'
	desc_hash := if use_cache { desc.hashcode() } else { u64(0) }
	if use_cache {
		mut state := unsafe { fd.state }
		state.lock.lock()
		if !state.disk_loaded {
			state.load_primary_cache_locked()
		}
		if cached := state.primary_cache[desc_hash] {
			if cached.sig == state.cache_sig && cached.path.len > 0 {
				if st := os.stat(cached.path) {
					if i64(st.mtime) == cached.mtime {
						state.lock.unlock()
						return DeferredFaceValue{
							has_value: true
							face:      DeferredFace{
								path:        cached.path
								face_index:  cached.face_index
								family_name: cached.family
								full_name:   cached.fullname
								variations:  desc.variations.clone()
							}
						}
					}
				}
			}
		}
		state.lock.unlock()
	}

	fc_config := fd.ensure_fonts_loaded()!
	pat := desc.to_fc_pattern()
	defer { pat.destroy() }

	fc_config.substitute_with_pat(pat, .pattern)
	pat.default_substitute()

	font_pattern := fc_config.font_match(pat) or {
		return DeferredFaceValue{}
	}
	charset := font_pattern.get(.charset, 0) or {
		font_pattern.destroy()
		return err
	}
	langset := font_pattern.get(.lang, 0) or {
		font_pattern.destroy()
		return err
	}

	if use_cache {
		file_val := font_pattern.get(.file, 0) or { fontconfig.ValueUnknown{} }
		if file_val is fontconfig.ValueString {
			path := file_val.value
			if path.len > 0 && !path.contains('\t') && !path.contains('\n') && os.exists(path) {
				index_val := font_pattern.get(.index, 0) or { fontconfig.ValueInteger{ value: 0 } }
				face_index := if index_val is fontconfig.ValueInteger { index_val.value } else { i32(0) }
				fam_val := font_pattern.get(.family, 0) or { fontconfig.ValueString{ value: '' } }
				family := if fam_val is fontconfig.ValueString { fam_val.value.replace('\t', ' ').replace('\n', ' ') } else { '' }
				full_val := font_pattern.get(.fullname, 0) or { fontconfig.ValueString{ value: family } }
				fullname := if full_val is fontconfig.ValueString { full_val.value.replace('\t', ' ').replace('\n', ' ') } else { family }
				mtime := os.file_last_mod_unix(path)
				mut state := unsafe { fd.state }
				state.lock.lock()
				state.primary_cache[desc_hash] = CachedPrimaryEntry{
					sig:        state.cache_sig
					path:       path
					face_index: face_index
					family:     family
					fullname:   fullname
					mtime:      mtime
				}
				state.save_primary_cache_locked()
				state.lock.unlock()
			}
		}
	}

	return DeferredFaceValue{
		has_value: true
		face:      DeferredFace{
			fontconfig_pattern: font_pattern
			fontconfig_charset: (charset as fontconfig.ValueCharSet).value
			fontconfig_langset: (langset as fontconfig.ValueLangSet).value
			variations:         desc.variations.clone()
		}
	}
}

// discover finds fonts matching the descriptor. Returns an iterator
// that can be used to build up the deferred fonts.
pub fn (fd &FontconfigDiscovery) discover(desc Descriptor) !FcDiscoverIterator {
	fc_config := fd.ensure_fonts_loaded()!

	// Build our pattern that we'll search for
	pat := desc.to_fc_pattern()

	fc_config.substitute_with_pat(pat, .pattern)
	pat.default_substitute()

	// Search
	res := fc_config.font_sort(pat, false, unsafe { nil })
	if res.result != .match_ {
		pat.destroy()
		return error('fontconfig: font sort failed')
	}

	return FcDiscoverIterator{
		config:     fc_config
		pattern:    pat
		set:        res.fs
		fonts:      res.fs.fonts()
		variations: desc.variations
		i:          0
	}
}

// discover_fallback is like discover but for fallback font discovery.
// Lazily ensures the full fontconfig database is loaded when fallback lookup
// is first needed.
pub fn (fd &FontconfigDiscovery) discover_fallback(mut collection Collection, desc Descriptor) !FcDiscoverIterator {
	_ = collection
	return fd.discover(desc)!
}

fn fallback_cache_key(desc Descriptor) u64 {
	mut h := SourceHash{}
	h.put_u32(desc.codepoint)
	h.put_bool(desc.bold)
	h.put_bool(desc.italic)
	return h.final()
}

// discover_fallback_cached returns a previously resolved fallback font path
// from the persistent cache without initializing Fontconfig.
pub fn (fd &FontconfigDiscovery) discover_fallback_cached(desc Descriptor) ?DeferredFaceValue {
	if desc.codepoint == 0 || fd.state == unsafe { nil }
		|| os.getenv('WITTY_DISABLE_FONT_CACHE') == '1' {
		return none
	}
	key := fallback_cache_key(desc)
	mut state := unsafe { fd.state }
	state.lock.lock()
	defer { state.lock.unlock() }
	if !state.fallback_disk_loaded {
		state.load_fallback_cache_locked()
	}
	cached := state.fallback_cache[key] or { return none }
	if cached.sig != state.cache_sig || cached.path.len == 0 {
		return none
	}
	st := os.stat(cached.path) or { return none }
	if i64(st.mtime) != cached.mtime {
		return none
	}
	mut codepoints := map[u32]bool{}
	codepoints[desc.codepoint] = true
	return DeferredFaceValue{
		has_value: true
		face:      DeferredFace{
			path:        cached.path
			face_index:  cached.face_index
			family_name: cached.family
			full_name:   cached.fullname
			codepoints:  codepoints
			variations:  desc.variations.clone()
		}
	}
}

// record_fallback_cache persists a resolved Fontconfig fallback face for desc.
pub fn (fd &FontconfigDiscovery) record_fallback_cache(desc Descriptor, face &DeferredFace) {
	if desc.codepoint == 0 || fd.state == unsafe { nil } || isnil(face.fontconfig_pattern)
		|| os.getenv('WITTY_DISABLE_FONT_CACHE') == '1' {
		return
	}
	file_val := face.fontconfig_pattern.get(.file, 0) or { return }
	if file_val !is fontconfig.ValueString {
		return
	}
	path := (file_val as fontconfig.ValueString).value
	if path.len == 0 || path.contains('\t') || path.contains('\n') {
		return
	}
	st := os.stat(path) or { return }
	index_val := face.fontconfig_pattern.get(.index, 0) or { fontconfig.ValueInteger{ value: 0 } }
	face_index := if index_val is fontconfig.ValueInteger { index_val.value } else { i32(0) }
	fam_val := face.fontconfig_pattern.get(.family, 0) or { fontconfig.ValueString{ value: '' } }
	family := if fam_val is fontconfig.ValueString {
		fam_val.value.replace('\t', ' ').replace('\n', ' ')
	} else {
		''
	}
	full_val := face.fontconfig_pattern.get(.fullname, 0) or {
		fontconfig.ValueString{ value: family }
	}
	fullname := if full_val is fontconfig.ValueString {
		full_val.value.replace('\t', ' ').replace('\n', ' ')
	} else {
		family
	}
	key := fallback_cache_key(desc)
	mut state := unsafe { fd.state }
	state.lock.lock()
	state.fallback_cache[key] = CachedPrimaryEntry{
		sig:        state.cache_sig
		path:       path
		face_index: face_index
		family:     family
		fullname:   fullname
		mtime:      i64(st.mtime)
	}
	state.save_fallback_cache_locked()
	state.lock.unlock()
}

fn file_mtime_or_zero(path string) i64 {
	if path.len == 0 {
		return 0
	}
	if st := os.stat(path) {
		return i64(st.mtime)
	}
	return 0
}

fn fontconfig_cache_signature() string {
	fc_file := os.getenv('FONTCONFIG_FILE')
	fc_file_mtime := file_mtime_or_zero(fc_file)
	etc_mtime := file_mtime_or_zero('/etc/fonts/fonts.conf')
	user_cfg := fontconfig_user_conf_path()
	user_cfg_mtime := file_mtime_or_zero(user_cfg)
	sys_fonts_mtime := file_mtime_or_zero('/usr/share/fonts')
	user_fonts_dir := os.join_path(os.home_dir(), '.local', 'share', 'fonts')
	user_fonts_mtime := file_mtime_or_zero(user_fonts_dir)
	return '${fc_file}|${fc_file_mtime}|${etc_mtime}|${user_cfg_mtime}|${sys_fonts_mtime}|${user_fonts_mtime}'
}

fn fontconfig_user_conf_path() string {
	xdg := os.getenv('XDG_CONFIG_HOME')
	base := if xdg.len > 0 { xdg } else { os.join_path(os.home_dir(), '.config') }
	if base.len == 0 {
		return ''
	}
	return os.join_path(base, 'fontconfig', 'fonts.conf')
}

fn fontconfig_fallback_cache_path() string {
	xdg := os.getenv('XDG_CACHE_HOME')
	base := if xdg.len > 0 { xdg } else { os.join_path(os.home_dir(), '.cache') }
	if base.len == 0 {
		return ''
	}
	return os.join_path(base, 'witty', 'fontconfig-fallback-v1.tsv')
}

fn (mut state FontconfigDiscoveryState) load_fallback_cache_locked() {
	state.fallback_disk_loaded = true
	path := fontconfig_fallback_cache_path()
	if path.len == 0 || !os.is_file(path) {
		return
	}
	content := os.read_file(path) or { return }
	for line in content.split_into_lines() {
		if line.len == 0 {
			continue
		}
		parts := line.split('\t')
		if parts.len != 7 {
			continue
		}
		key := parts[0].u64()
		if key == 0 {
			continue
		}
		state.fallback_cache[key] = CachedPrimaryEntry{
			sig:        parts[1]
			path:       parts[2]
			face_index: i32(parts[3].int())
			mtime:      parts[4].i64()
			family:     parts[5]
			fullname:   parts[6]
		}
	}
}

fn (state &FontconfigDiscoveryState) save_fallback_cache_locked() {
	path := fontconfig_fallback_cache_path()
	if path.len == 0 {
		return
	}
	dir := os.dir(path)
	os.mkdir_all(dir) or { return }
	mut lines := []string{cap: state.fallback_cache.len}
	for key, entry in state.fallback_cache {
		if entry.path.len == 0 {
			continue
		}
		lines << '${key}\t${entry.sig}\t${entry.path}\t${entry.face_index}\t${entry.mtime}\t${entry.family}\t${entry.fullname}'
	}
	os.write_file(path, lines.join('\n') + '\n') or {}
}

fn fontconfig_primary_cache_path() string {
	xdg := os.getenv('XDG_CACHE_HOME')
	base := if xdg.len > 0 { xdg } else { os.join_path(os.home_dir(), '.cache') }
	if base.len == 0 {
		return ''
	}
	return os.join_path(base, 'witty', 'fontconfig-primary-v1.tsv')
}

fn (mut state FontconfigDiscoveryState) load_primary_cache_locked() {
	state.disk_loaded = true
	path := fontconfig_primary_cache_path()
	if path.len == 0 || !os.is_file(path) {
		return
	}
	content := os.read_file(path) or { return }
	for line in content.split_into_lines() {
		if line.len == 0 {
			continue
		}
		parts := line.split('\t')
		if parts.len != 7 {
			continue
		}
		key := parts[0].u64()
		if key == 0 {
			continue
		}
		state.primary_cache[key] = CachedPrimaryEntry{
			sig:        parts[1]
			path:       parts[2]
			face_index: i32(parts[3].int())
			mtime:      parts[4].i64()
			family:     parts[5]
			fullname:   parts[6]
		}
	}
}

fn (state &FontconfigDiscoveryState) save_primary_cache_locked() {
	path := fontconfig_primary_cache_path()
	if path.len == 0 {
		return
	}
	dir := os.dir(path)
	os.mkdir_all(dir) or { return }
	mut lines := []string{cap: state.primary_cache.len}
	for key, entry in state.primary_cache {
		if entry.path.len == 0 {
			continue
		}
		lines << '${key}\t${entry.sig}\t${entry.path}\t${entry.face_index}\t${entry.mtime}\t${entry.family}\t${entry.fullname}'
	}
	os.write_file(path, lines.join('\n') + '\n') or {}
}

// FcDiscoverIterator iterates over fontconfig discovery results.
pub struct FcDiscoverIterator {
pub mut:
	config     fontconfig.Config
	pattern    &fontconfig.Pattern = unsafe { nil }
	set        &fontconfig.FontSet = unsafe { nil }
	fonts      []&fontconfig.Pattern
	variations []Variation
	i          int
}

// deinit releases the iterator resources.
pub fn (mut it FcDiscoverIterator) deinit() {
	if it.set != unsafe { nil } {
		it.set.destroy()
	}
	if it.pattern != unsafe { nil } {
		it.pattern.destroy()
	}
}

// next returns the next deferred face or an empty value when exhausted.
pub fn (mut it FcDiscoverIterator) next() !DeferredFaceValue {
	if it.i >= it.fonts.len {
		return DeferredFaceValue{}
	}
	candidate := it.fonts[it.i]
	font_pattern := it.config.font_render_prepare(it.pattern, candidate)!
	it.i++
	charset := font_pattern.get(.charset, 0) or {
		font_pattern.destroy()
		return err
	}
	langset := font_pattern.get(.lang, 0) or {
		font_pattern.destroy()
		return err
	}
	return DeferredFaceValue{
		has_value: true
		face: DeferredFace{
			fontconfig_pattern: font_pattern
			fontconfig_charset: (charset as fontconfig.ValueCharSet).value
			fontconfig_langset: (langset as fontconfig.ValueLangSet).value
			variations: it.variations.clone()
		}
	}
}

// ============================================================
// CoreTextDiscovery
// ============================================================

// Score represents the sorting score for font discovery results.
// It is used as a packed integer so that scores can be compared
// numerically but built symbolically.
//
// The fields are defined in increasing order of precedence
// (least significant to most significant in the packed integer).
pub struct Score {
mut:
	value u32
}

pub fn Score.init(glyph_count u16, fuzzy_style u8, bold bool, italic bool, exact_style bool, monospace bool, codepoint bool) Score {
	return Score{
		value: u32(glyph_count) | (u32(fuzzy_style) << 16) | (u32(bold) << 24) | (u32(italic) << 25) | (u32(exact_style) << 26) | (u32(monospace) << 27) | (u32(codepoint) << 28)
	}
}

pub fn (self Score) glyph_count() u16 {
	return u16(self.value)
}

pub fn (self Score) fuzzy_style() u8 {
	return u8(self.value >> 16)
}

pub fn (self Score) bold() bool {
	return self.value & (1 << 24) != 0
}

pub fn (self Score) italic() bool {
	return self.value & (1 << 25) != 0
}

pub fn (self Score) exact_style() bool {
	return self.value & (1 << 26) != 0
}

pub fn (self Score) monospace() bool {
	return self.value & (1 << 27) != 0
}

pub fn (self Score) codepoint() bool {
	return self.value & (1 << 28) != 0
}

// int returns the packed score used for numeric comparison. Higher scores
// sort earlier.
pub fn (self Score) int() u32 {
	return self.value
}

// Note: DeferredFace is defined in face.v
