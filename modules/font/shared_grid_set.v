module font

import sync
import numparse
import fontstyle
import log

// This structure contains a set of SharedGrid structures keyed by
// unique font configuration.
//
// Most terminals (surfaces) will share the same font configuration.
// This structure allows expensive font information such as
// the font atlas, glyph cache, font faces, etc. to be shared.
//
// This structure is thread-safe when the operations are documented
// as thread-safe.
//
// Translated from ghostty/src/font/SharedGridSet.zig

// ============================================================
// SharedGridSet
// ============================================================

// SharedGridSet manages a set of SharedGrid instances keyed by font
// configuration. It allows multiple surfaces with the same font config
// to share a single SharedGrid.
pub struct SharedGridSet {
pub mut:
	// The map of font configurations to SharedGrid instances.
	grids []ReffedGridEntry

	// The font library that is used for all font groups.
	font_lib Library

	// Font discovery is initialized lazily because Fontconfig/CoreText setup
	// is relatively expensive and some library users only use embedded faces.
	font_discover             Discover
	font_discover_initialized bool

	// Lock to protect multi-threaded access to the map.
	lock &sync.Mutex = unsafe { nil }
}

// Initialize a new SharedGridSet.
pub fn SharedGridSet.init() !SharedGridSet {
	font_lib := Library.init()!

	return SharedGridSet{
		font_lib: font_lib
		lock:     sync.new_mutex()
	}
}

// deinit releases all resources owned by the SharedGridSet.
pub fn (mut self SharedGridSet) deinit() {
	for mut entry in self.grids {
		entry.key.deinit()
		entry.grid.deinit()
	}
	self.grids = []

	if self.font_discover_initialized {
		self.font_discover.deinit()
		self.font_discover_initialized = false
	}

	self.font_lib.deinit()
}

// Returns the number of cached grids.
pub fn (self &SharedGridSet) count() uint {
	self.lock.lock()
	defer { self.lock.unlock() }
	return uint(self.grids.len)
}

// Initialize a SharedGrid for the given font configuration. If the
// SharedGrid is not present it will be initialized with a ref count of
// 1. If it is present, the ref count will be incremented.
//
// This is NOT thread-safe.
//
// The returned data (key and grid) should never be freed. The memory is
// owned by the set and will be freed when the ref count reaches zero.
pub fn (mut self SharedGridSet) ref(config &DerivedConfig, font_size DesiredSize) !(Key, &SharedGrid) {
	mut key := Key.init(config, font_size)!

	self.lock.lock()
	defer { self.lock.unlock() }
	hashcode := key.hashcode()

	// Check if we already have a grid for this config
	for mut entry in self.grids {
		if entry.hashcode == hashcode {
			log.debug('found cached grid for font config')

			// We can deinit the key because we found a cached value.
			key.deinit()

			// Increment our ref count and return the cache
			entry.ref_count += 1
			return entry.key, entry.grid
		}
	}

	log.debug('initializing new grid for font config')

	// A new font config, initialize the cache.

	// Build our collection.
	mut c := self.collection(&key, font_size, config) or {
		key.deinit()
		return err
	}

	// Setup our enabled/disabled styles
	mut styles := StyleStatus.init_fill(true)
	styles.set(.bold, !config.font_style_bold.is_false())
	styles.set(.italic, !config.font_style_italic.is_false())
	styles.set(.bold_italic, !config.font_style_bold_italic.is_false())

	// Keep discovery lazy until a missing glyph, codepoint override, or
	// deferred non-regular style actually needs Fontconfig/CoreText.
	mut discover := if self.font_discover_initialized {
		&self.font_discover
	} else {
		&Discover(unsafe { nil })
	}
	mut discover_fn := DiscoverInitFn(unsafe { nil })
	mut discover_ctx := unsafe { nil }
	if self.font_lib.backend.has_coretext() || self.font_lib.backend.has_fontconfig() {
		discover_fn = shared_grid_set_ensure_discover
		discover_ctx = voidptr(self)
	}
	mut resolver := CodepointResolver{
		collection:    c
		styles:        styles
		discover:      discover
		discover_fn:   discover_fn
		discover_ctx:  discover_ctx
		codepoint_map: key.codepoint_map
	}

	sg := SharedGrid.init(resolver) or {
		resolver.deinit()
		key.deinit()
		return err
	}
	grid := &sg

	self.grids << ReffedGridEntry{
		key:       key
		hashcode:  hashcode
		grid:      grid
		ref_count: 1
	}

	return key, grid
}

// Builds the Collection for the given configuration key and
// initial font size.
fn (mut self SharedGridSet) collection(key &Key, size DesiredSize, config &DerivedConfig) !Collection {
	// A quick note on memory management:
	// - font_lib is owned by the SharedGridSet
	// - metric_modifiers is owned by the key which is freed only when
	//   the ref count for this grid reaches zero.
	load_options := LoadOptions{
		library:             self.font_lib
		size:                size
		freetype_load_flags: key.freetype_load_flags
	}

	mut c := Collection.init()
	mut complete := false
	defer {
		if !complete {
			c.deinit()
		}
	}
	c.load_options = load_options
	c.metric_modifiers = key.metric_modifiers

	has_discovery_backend := self.font_lib.backend.has_coretext()
		|| self.font_lib.backend.has_fontconfig()
	regular_descriptors := key.descriptors_for_style(.regular)
	if regular_descriptors.len > 0 && has_discovery_backend {
		// Discover only .regular synchronously so initial grid metrics can be
		// computed without blocking startup on bold/italic/bold_italic queries.
		mut disco := self.discover_locked()!
		discover_style_descriptors(mut c, disco, .regular, regular_descriptors)!
	}

	// Our built-in font will be used as a backup. If no configured regular
	// face exists yet, load the embedded regular face eagerly so grid metrics
	// can be computed; defer the remaining styles and fallback faces until first miss.
	used_embedded_primary := c.regular_faces.len == 0
	c.pending_style_discovery.synthetic = config.font_synthetic_style
	c.pending_style_discovery.has_synthetic = true
	c.pending_style_discovery.used_embedded_primary = used_embedded_primary
	if has_discovery_backend {
		for style in [Style.bold, .italic, .bold_italic] {
			style_descs := key.descriptors_for_style(style)
			if !used_embedded_primary || style_descs.len > 0 {
				c.pending_style_discovery.descriptors[int(style)] = style_descs.clone()
				c.pending_style_discovery.pending[int(style)] = true
			}
		}
	} else if !used_embedded_primary {
		c.complete_styles(config.font_synthetic_style)!
	}
	embedded_text_adjustment := if used_embedded_primary {
		SizeAdjustment.none_
	} else {
		default_fallback_adjustment
	}
	if used_embedded_primary {
		_ = c.add(Face.init_mem(self.font_lib, embedded_variable_bytes(), load_options.face_options())!, AddOptions{
			style:           .regular
			fallback:        true
			size_adjustment: .none_
		})!
	} else {
		c.add_pending_embedded(PendingEmbeddedFace{
			kind:    .text_style
			data_fn: embedded_variable_bytes
			opts:    AddOptions{
				style:           .regular
				fallback:        true
				size_adjustment: default_fallback_adjustment
			}
		})
	}

	$if !embedded_fonts_minimal ? {
		// Bold variant with weight=700
		c.add_pending_embedded(PendingEmbeddedFace{
			kind:       .text_style
			data_fn:    embedded_variable_bytes
			variations: [
				Variation{
					id:    VariationId{
						value: u32(`w`) << 24 | u32(`g`) << 16 | u32(`h`) << 8 | u32(`t`)
					}
					value: 700
				},
			]
			opts:       AddOptions{
				style:           .bold
				fallback:        true
				size_adjustment: embedded_text_adjustment
			}
		})

		// Italic variant
		c.add_pending_embedded(PendingEmbeddedFace{
			kind:    .text_style
			data_fn: embedded_variable_italic_bytes
			opts:    AddOptions{
				style:           .italic
				fallback:        true
				size_adjustment: embedded_text_adjustment
			}
		})

		// Bold-italic variant with weight=700
		c.add_pending_embedded(PendingEmbeddedFace{
			kind:       .text_style
			data_fn:    embedded_variable_italic_bytes
			variations: [
				Variation{
					id:    VariationId{
						value: u32(`w`) << 24 | u32(`g`) << 16 | u32(`h`) << 8 | u32(`t`)
					}
					value: 700
				},
			]
			opts:       AddOptions{
				style:           .bold_italic
				fallback:        true
				size_adjustment: embedded_text_adjustment
			}
		})

		// Nerd-font symbols fallback.
		c.add_pending_embedded(PendingEmbeddedFace{
			kind:    .symbols
			data_fn: embedded_symbols_nerd_font_bytes
			opts:    AddOptions{
				style:           .regular
				fallback:        true
				// No size adjustment for the symbols font.
				size_adjustment: .none_
			}
		})

		// Prefer the platform emoji face on macOS, deferred until an emoji
		// fallback lookup actually runs. Other targets use the bundled
		// color and text emoji faces.
		mut add_embedded_emoji := true
		$if macos {
			if has_discovery_backend {
				add_embedded_emoji = false
				c.pending_platform_emoji = Descriptor{
					family: 'Apple Color Emoji'
					size:   size.points
				}
			}
		}
		if add_embedded_emoji {
			c.add_pending_embedded(PendingEmbeddedFace{
				kind:    .emoji_color
				data_fn: embedded_emoji_bytes
				opts:    AddOptions{
					style:           .regular
					fallback:        true
					size_adjustment: .none_
				}
			})
			c.add_pending_embedded(PendingEmbeddedFace{
				kind:    .emoji_text
				data_fn: embedded_emoji_text_bytes
				opts:    AddOptions{
					style:           .regular
					fallback:        true
					size_adjustment: .none_
				}
			})
		}
	}
	complete = true
	return c
}

// Initialize discovery once for the lifetime of the set. Fontconfig in
// particular is not safe to repeatedly tear down and initialize.
// Caller must hold self.lock.
fn (mut self SharedGridSet) discover_locked() !&Discover {
	if !self.font_discover_initialized {
		self.font_discover = Discover.init_backend(self.font_lib.backend)
		self.font_discover_initialized = true
	}
	return &self.font_discover
}

fn (mut self SharedGridSet) ensure_discover() !&Discover {
	self.lock.lock()
	defer { self.lock.unlock() }
	return self.discover_locked()!
}

fn shared_grid_set_ensure_discover(ctx voidptr) !&Discover {
	if ctx == unsafe { nil } {
		return error('missing shared grid set')
	}
	mut set := unsafe { &SharedGridSet(ctx) }
	return set.ensure_discover()
}

fn discover_style_descriptors(mut collection Collection, disco &Discover, style Style, descriptors []Descriptor) ! {
	lo_size := if lo := collection.load_options { lo.size.points } else { f32(0) }
	for base_desc in descriptors {
		mut desc := base_desc.clone()
		if lo_size > 0 {
			desc.size = lo_size
		}
		if add_discovered_face(mut collection, disco, desc, AddOptions{
			style:           style
			fallback:        false
			size_adjustment: .none_
		})!
		{
			continue
		}

		// Variable fonts sometimes omit the bold/italic symbolic trait even
		// though their axes can produce the requested style. Retry without
		// the trait filter in that case, exactly as Ghostty does.
		if style != .regular && desc.variations.len > 0 {
			mut retry := desc.clone()
			retry.bold = false
			retry.italic = false
			if add_discovered_face(mut collection, disco, retry, AddOptions{
				style:           style
				fallback:        false
				size_adjustment: .none_
			})!
			{
				continue
			}
		}

		log.warn('font-family ${style} not found: ${desc.family or { '' }}')
	}
}

// Add the first discovery result as a deferred face. Ownership transfers to
// the collection on success and remains local on error.
fn add_discovered_face(mut collection Collection, disco &Discover, desc Descriptor, opts AddOptions) !bool {
	value := disco.discover_first(desc)!
	if !value.has_value {
		return false
	}
	mut deferred := value.face
	if isnil(deferred.fontconfig_pattern) && isnil(deferred.coretext.ct_font) && deferred.path.len > 0 {
		log.info('font ${opts.style}: ${deferred.full_name}')
		if opts.style != .regular {
			collection.add_deferred(deferred, opts) or {
				deferred.deinit()
				return err
			}
			return true
		}
		if lo := collection.load_options {
			if face := deferred.load(lo.library, lo.face_options()) {
				collection.add(face, opts) or {
					mut f := face
					f.deinit()
					deferred.deinit()
					return err
				}
				deferred.deinit()
				return true
			}
		}
		deferred.deinit()
		mut it := disco.discover(desc)!
		defer { it.deinit() }
		fallback_value := it.next()!
		if !fallback_value.has_value {
			return false
		}
		mut fb_deferred := fallback_value.face
		collection.add_deferred(fb_deferred, opts) or {
			fb_deferred.deinit()
			return err
		}
		return true
	}
	mut name_buf := []u8{len: 256}
	name := deferred.name(mut name_buf) or {
		deferred.deinit()
		return err
	}
	log.info('font ${opts.style}: ${name}')
	collection.add_deferred(deferred, opts) or {
		deferred.deinit()
		return err
	}
	return true
}

// Decrement the ref count for the given key. If the ref count is zero,
// the grid will be deinitialized and removed from the map.
pub fn (mut self SharedGridSet) deref(key Key) {
	self.lock.lock()
	defer { self.lock.unlock() }
	hashcode := key.hashcode()

	for i, mut entry in self.grids {
		if entry.hashcode == hashcode {
			assert entry.ref_count >= 1

			// If we have more than one reference, decrement and return.
			if entry.ref_count > 1 {
				self.grids[i].ref_count -= 1
				return
			}

			// We are at a zero ref count so deinit the group and remove.
			self.grids[i].key.deinit()
			self.grids[i].grid.deinit()
			self.grids.delete(i)
			return
		}
	}
}

// ============================================================
// ReffedGridEntry
// ============================================================

// Ref-counted SharedGrid entry in the map.
struct ReffedGridEntry {
mut:
	key       Key
	hashcode  u64
	grid      &SharedGrid = unsafe { nil }
	ref_count u32
}

// ============================================================
// DerivedConfig
// ============================================================

// This is the configuration required to create a key without having
// to keep the full Ghostty configuration around.
//
// In the original Zig code, this uses Zig's arena allocator and
// config-specific repeatable types. In V, we use simpler types.
pub struct DerivedConfig {
pub mut:
	font_family                    []string
	font_family_bold               []string
	font_family_italic             []string
	font_family_bold_italic        []string
	font_style                     fontstyle.FontStyle = fontstyle.FontStyleDefault{}
	font_style_bold                fontstyle.FontStyle = fontstyle.FontStyleDefault{}
	font_style_italic              fontstyle.FontStyle = fontstyle.FontStyleDefault{}
	font_style_bold_italic         fontstyle.FontStyle = fontstyle.FontStyleDefault{}
	font_variation                 []Variation
	font_variation_bold            []Variation
	font_variation_italic          []Variation
	font_variation_bold_italic     []Variation
	font_codepoint_map             CodepointMap
	font_synthetic_style           FontSyntheticStyle
	adjust_cell_width              ?MetricsModifier
	adjust_cell_height             ?MetricsModifier
	adjust_font_baseline           ?MetricsModifier
	adjust_underline_position      ?MetricsModifier
	adjust_underline_thickness     ?MetricsModifier
	adjust_strikethrough_position  ?MetricsModifier
	adjust_strikethrough_thickness ?MetricsModifier
	adjust_overline_position       ?MetricsModifier
	adjust_overline_thickness      ?MetricsModifier
	adjust_cursor_thickness        ?MetricsModifier
	adjust_cursor_height           ?MetricsModifier
	adjust_box_thickness           ?MetricsModifier
	adjust_icon_height             ?MetricsModifier
	freetype_load_flags            FreetypeLoadFlags = freetype_load_flags_default
}

// init clones the font configuration needed by SharedGridSet. Ghostty accepts
// either the full Config or another DerivedConfig through anytype; the generic
// V entry point preserves the same two shapes without importing configpkg and
// creating a module cycle.
pub fn DerivedConfig.init[T](config &T) !DerivedConfig {
	$if T is DerivedConfig {
		return DerivedConfig{
			font_family:                    config.font_family.clone()
			font_family_bold:               config.font_family_bold.clone()
			font_family_italic:             config.font_family_italic.clone()
			font_family_bold_italic:        config.font_family_bold_italic.clone()
			font_style:                     config.font_style.clone()
			font_style_bold:                config.font_style_bold.clone()
			font_style_italic:              config.font_style_italic.clone()
			font_style_bold_italic:         config.font_style_bold_italic.clone()
			font_variation:                 config.font_variation.clone()
			font_variation_bold:            config.font_variation_bold.clone()
			font_variation_italic:          config.font_variation_italic.clone()
			font_variation_bold_italic:     config.font_variation_bold_italic.clone()
			font_codepoint_map:             config.font_codepoint_map.clone()
			font_synthetic_style:           config.font_synthetic_style
			adjust_cell_width:              config.adjust_cell_width
			adjust_cell_height:             config.adjust_cell_height
			adjust_font_baseline:           config.adjust_font_baseline
			adjust_underline_position:      config.adjust_underline_position
			adjust_underline_thickness:     config.adjust_underline_thickness
			adjust_strikethrough_position:  config.adjust_strikethrough_position
			adjust_strikethrough_thickness: config.adjust_strikethrough_thickness
			adjust_overline_position:       config.adjust_overline_position
			adjust_overline_thickness:      config.adjust_overline_thickness
			adjust_cursor_thickness:        config.adjust_cursor_thickness
			adjust_cursor_height:           config.adjust_cursor_height
			adjust_box_thickness:           config.adjust_box_thickness
			adjust_icon_height:             config.adjust_icon_height
			freetype_load_flags:            config.freetype_load_flags
		}
	} $else {
		return DerivedConfig{
			font_family:                    config.font_family.clone()
			font_family_bold:               config.font_family_bold.clone()
			font_family_italic:             config.font_family_italic.clone()
			font_family_bold_italic:        config.font_family_bold_italic.clone()
			font_style:                     config.font_style.clone()
			font_style_bold:                config.font_style_bold.clone()
			font_style_italic:              config.font_style_italic.clone()
			font_style_bold_italic:         config.font_style_bold_italic.clone()
			font_variation:                 config.font_variation.list.clone()
			font_variation_bold:            config.font_variation_bold.list.clone()
			font_variation_italic:          config.font_variation_italic.list.clone()
			font_variation_bold_italic:     config.font_variation_bold_italic.list.clone()
			font_codepoint_map:             config.font_codepoint_map.map.clone()
			font_synthetic_style:           config.font_synthetic_style
			adjust_cell_width:              config.adjust_cell_width
			adjust_cell_height:             config.adjust_cell_height
			adjust_font_baseline:           config.adjust_font_baseline
			adjust_underline_position:      config.adjust_underline_position
			adjust_underline_thickness:     config.adjust_underline_thickness
			adjust_strikethrough_position:  config.adjust_strikethrough_position
			adjust_strikethrough_thickness: config.adjust_strikethrough_thickness
			adjust_overline_position:       config.adjust_overline_position
			adjust_overline_thickness:      config.adjust_overline_thickness
			adjust_cursor_thickness:        config.adjust_cursor_thickness
			adjust_cursor_height:           config.adjust_cursor_height
			adjust_box_thickness:           config.adjust_box_thickness
			adjust_icon_height:             config.adjust_icon_height
			freetype_load_flags:            config.freetype_load_flags
		}
	}
}

// deinit releases resources.
pub fn (mut self DerivedConfig) deinit() {
	self.font_family = []
	self.font_family_bold = []
	self.font_family_italic = []
	self.font_family_bold_italic = []
	self.font_variation = []
	self.font_variation_bold = []
	self.font_variation_italic = []
	self.font_variation_bold_italic = []
	self.font_codepoint_map.deinit()
}

// ============================================================
// Key
// ============================================================

// The key used to uniquely identify a font configuration.
pub struct Key {
pub mut:
	// The descriptors used for all the fonts added to the
	// initial group, including all styles. This is hashed
	// in order so the order matters. All users of the struct
	// should ensure that the order is consistent.
	descriptors []Descriptor

	// These are the offsets into the descriptors array for
	// each style. For example, bold is from
	// offsets[int(Style.bold) - 1] to
	// offsets[int(Style.bold)].
	style_offsets [4]uint

	// The codepoint map configuration.
	codepoint_map CodepointMap

	// The metric modifier set configuration.
	metric_modifiers MetricsModifierSet

	// The configured font size for this key. We don't use this
	// directly but it is used as part of the hash for the
	// font grid.
	font_size DesiredSize = DesiredSize{
		points: 12
	}

	// The freetype load flags configuration, only non-void if the
	// freetype backend is enabled.
	freetype_load_flags FreetypeLoadFlags = freetype_load_flags_default
}

// init creates a Key from a DerivedConfig and font size.
pub fn Key.init(config_src &DerivedConfig, font_size DesiredSize) !Key {
	mut descriptors := []Descriptor{}

	// Regular family descriptors
	for family in config_src.font_family {
		descriptors << Descriptor{
			family:     family
			style:      config_src.font_style.name_value()
			size:       font_size.points
			variations: config_src.font_variation
		}
	}

	// Bold family descriptors
	// In all the styled cases below, we prefer to specify an exact
	// style via the `font-style` configuration. If a style is not
	// specified, we use the discovery mechanism to search for a
	// style category such as bold, italic, etc. We can't specify both
	// because the latter will restrict the search to only that. If
	// a user says `font-style = italic` for the bold face for example,
	// no results would be found if we restrict to ALSO searching for
	// italic.
	for family in config_src.font_family_bold {
		bold_style := config_src.font_style_bold.name_value()
		descriptors << Descriptor{
			family:     family
			style:      bold_style
			size:       font_size.points
			bold:       bold_style == none
			variations: config_src.font_variation_bold
		}
	}

	// Italic family descriptors
	for family in config_src.font_family_italic {
		italic_style := config_src.font_style_italic.name_value()
		descriptors << Descriptor{
			family:     family
			style:      italic_style
			size:       font_size.points
			italic:     italic_style == none
			variations: config_src.font_variation_italic
		}
	}

	// Bold-italic family descriptors
	for family in config_src.font_family_bold_italic {
		bi_style := config_src.font_style_bold_italic.name_value()
		descriptors << Descriptor{
			family:     family
			style:      bi_style
			size:       font_size.points
			bold:       bi_style == none
			italic:     bi_style == none
			variations: config_src.font_variation_bold_italic
		}
	}

	// Setup the codepoint map
	codepoint_map := if config_src.font_codepoint_map.entries.len > 0 {
		config_src.font_codepoint_map.clone()
	} else {
		CodepointMap{}
	}

	// Metric modifiers
	mut metric_modifiers := MetricsModifierSet{}
	if m := config_src.adjust_cell_width {
		metric_modifiers.put(.cell_width, m)
	}
	if m := config_src.adjust_cell_height {
		metric_modifiers.put(.cell_height, m)
	}
	if m := config_src.adjust_font_baseline {
		metric_modifiers.put(.cell_baseline, m)
	}
	if m := config_src.adjust_underline_position {
		metric_modifiers.put(.underline_position, m)
	}
	if m := config_src.adjust_underline_thickness {
		metric_modifiers.put(.underline_thickness, m)
	}
	if m := config_src.adjust_strikethrough_position {
		metric_modifiers.put(.strikethrough_position, m)
	}
	if m := config_src.adjust_strikethrough_thickness {
		metric_modifiers.put(.strikethrough_thickness, m)
	}
	if m := config_src.adjust_overline_position {
		metric_modifiers.put(.overline_position, m)
	}
	if m := config_src.adjust_overline_thickness {
		metric_modifiers.put(.overline_thickness, m)
	}
	if m := config_src.adjust_cursor_thickness {
		metric_modifiers.put(.cursor_thickness, m)
	}
	if m := config_src.adjust_cursor_height {
		metric_modifiers.put(.cursor_height, m)
	}
	if m := config_src.adjust_box_thickness {
		metric_modifiers.put(.box_thickness, m)
	}
	if m := config_src.adjust_icon_height {
		metric_modifiers.put(.icon_height, m)
	}

	regular_offset := uint(config_src.font_family.len)
	bold_offset := regular_offset + uint(config_src.font_family_bold.len)
	italic_offset := bold_offset + uint(config_src.font_family_italic.len)
	bold_italic_offset := italic_offset + uint(config_src.font_family_bold_italic.len)

	return Key{
		descriptors:         descriptors
		style_offsets:       [regular_offset, bold_offset, italic_offset, bold_italic_offset]!
		codepoint_map:       codepoint_map
		metric_modifiers:    metric_modifiers
		font_size:           font_size
		freetype_load_flags: config_src.freetype_load_flags
	}
}

// deinit releases resources.
pub fn (mut self Key) deinit() {
	self.descriptors = []
	self.codepoint_map.deinit()
	self.metric_modifiers.deinit()
}

// Get the descriptors for the given font style that can be
// used with discovery.
pub fn (self &Key) descriptors_for_style(style Style) []Descriptor {
	idx := int(style)
	start := if idx == 0 { uint(0) } else { self.style_offsets[idx - 1] }
	end := self.style_offsets[idx]
	return self.descriptors[start..end]
}

// hashcode returns a hash code that can be used to uniquely identify
// this font configuration.
pub fn (self &Key) hashcode() u64 {
	mut hasher := SourceHash{}
	self.hash(mut hasher)
	return hasher.final()
}

// hash writes this font configuration to the supplied source-compatible
// hasher in Ghostty's field order.
pub fn (self &Key) hash(mut hasher SourceHash) {
	// Hash font size using its exact source bit representation.
	hasher.put_f32(self.font_size.points)
	hasher.put_u16(self.font_size.xdpi)
	hasher.put_u16(self.font_size.ydpi)

	// Hash descriptors directly into the same stream.
	hasher.put_u64(u64(self.descriptors.len))
	for d in self.descriptors {
		d.hash(mut hasher)
	}

	self.codepoint_map.hash(mut hasher)

	hasher.put_u64(u64(self.metric_modifiers.count()))

	// Ghostty hashes this packed struct as one byte in declaration order.
	if Backend.selected_().has_freetype() { hasher.put_u8(self.freetype_load_flags.int_val()) }
	// Hash metric modifier values
	if self.metric_modifiers.count() > 0 {
		$for enum_value in MetricsKey.values {
			mk := MetricsKey(enum_value.value)
			// Index the map directly: V 0.5.2 master does not unwrap the
			// ?MetricsModifier from get() inside this $for.
			if m := self.metric_modifiers.entries[int(mk)] {
				hasher.put_u8(u8(mk))
				m.hash(mut hasher)
			}
		}
	}
}

// ============================================================
// MetricsKey
// ============================================================

// MetricsKey is an enum of all the available metrics keys that
// can be modified by metric modifiers.
pub enum MetricsKey as u8 {
	cell_width
	cell_height
	cell_baseline
	underline_position
	underline_thickness
	strikethrough_position
	strikethrough_thickness
	overline_position
	overline_thickness
	box_thickness
	cursor_thickness
	cursor_height
	icon_height
	icon_height_single
	face_width
	face_height
	face_y
}

// ============================================================
// MetricsModifier
// ============================================================

// A modifier to apply to a metrics value. The modifier value represents
// a delta, so percent is a percentage to change, not a percentage of.
// For example, "20%" is 20% larger, not 20% of the value. Likewise,
// an absolute value of "20" is 20 larger, not literally 20.
pub type MetricsModifier = MetricsModifierPercent | MetricsModifierAbsolute

pub struct MetricsModifierPercent {
pub:
	value f64
}

pub struct MetricsModifierAbsolute {
pub:
	value i32
}

// format_entry is Metrics.Modifier.formatEntry. Percent modifiers store a
// multiplier, so the configuration value converts it back to a delta percent.
pub fn (m MetricsModifier) format_entry() string {
	return match m {
		MetricsModifierPercent {
			value := (m.value - 1.0) * 100.0
			if value == f64(i64(value)) {
				'${i64(value)}%'
			} else {
				'${value}%'
			}
		}
		MetricsModifierAbsolute {
			m.value.str()
		}
	}
}

// hash writes the active tagged-union payload exactly as Ghostty does.
pub fn (m MetricsModifier) hash(mut hasher SourceHash) {
	match m {
		MetricsModifierPercent {
			hasher.put_u8(0)
			hasher.put_f64(m.value)
		}
		MetricsModifierAbsolute {
			hasher.put_u8(1)
			hasher.put_i32(m.value)
		}
	}
}

// parse parses a modifier value. If the value ends in "%" it is assumed to be
// a percent, otherwise the value is parsed as an integer.
//
// A percent modifier stores the multiplier: "20%" -> 1.2, "-20%" -> 0.8, and
// any value <= -100% clamps to 0.
pub fn MetricsModifier.parse(input string) !MetricsModifier {
	if input.len == 0 {
		return error('invalid format')
	}

	if input[input.len - 1] == `%` {
		mut percent := numparse.parse_f64(input[0..input.len - 1]) or {
			return error('invalid format')
		}
		percent /= 100.0

		if percent <= -1.0 {
			return MetricsModifier(MetricsModifierPercent{
				value: 0
			})
		}
		return MetricsModifier(MetricsModifierPercent{
			value: 1.0 + percent
		})
	}

	n := parse_metrics_i32(input) or { return error('invalid format') }
	return MetricsModifier(MetricsModifierAbsolute{
		value: n
	})
}

// parse_cli is the optional-value adapter used by the configuration parser.
pub fn MetricsModifier.parse_cli(input ?string) !MetricsModifier {
	value := input or { return error('value required') }
	return MetricsModifier.parse(value)
}

// Direct translation of `std.fmt.parseInt(i32, input, 10)`.
fn parse_metrics_i32(input string) ?i32 {
	return i32(numparse.parse_int_signed(input, 32, 10) or { return none })
}

// apply applies this modifier to the numeric field types retained by Metrics.
// Zig expresses this with anytype; V specializes the same entry point at each
// concrete call site.
pub fn (m MetricsModifier) apply[T](v T) T {
	$if T is u32 {
		return metrics_modifier_apply_u32(m, v)
	} $else $if T is i32 {
		return metrics_modifier_apply_i32(m, v)
	} $else $if T is f64 {
		return metrics_modifier_apply_f64(m, v)
	} $else {
		panic('unsupported metrics modifier type')
	}
}

// ============================================================
// MetricsModifierSet
// ============================================================

// MetricsModifierSet maps metrics keys to modifiers.
pub struct MetricsModifierSet {
mut:
	entries map[int]MetricsModifier
}

// put adds or replaces a modifier for the given key.
pub fn (mut self MetricsModifierSet) put(key MetricsKey, val MetricsModifier) {
	self.entries[int(key)] = val
}

// get returns the modifier for the given key, or none if not set.
pub fn (self &MetricsModifierSet) get(key MetricsKey) ?MetricsModifier {
	return self.entries[int(key)] or { return none }
}

// count returns the number of modifiers in the set.
pub fn (self &MetricsModifierSet) count() uint {
	return uint(self.entries.len)
}

// deinit releases the modifier map.
pub fn (mut self MetricsModifierSet) deinit() {
	self.entries = map[int]MetricsModifier{}
}
