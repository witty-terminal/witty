module font

// V representation of discovery.zig's compile-time backend switch. FreeType
// and WebCanvas deliberately have no discovery backend in the source.
pub struct Discover {
pub:
	backend Backend
mut:
	fontconfig   FontconfigDiscovery
	dwrite       voidptr = unsafe { nil }
	dwrite_ready bool
}

pub fn Discover.init() Discover {
	return Discover.init_backend(Backend.selected_())
}

pub fn Discover.init_backend(backend Backend) Discover {
	if backend.has_directwrite() {
		$if windows {
			if native := DWriteDiscovery.init() {
				mut boxed := &DWriteDiscovery{}
				unsafe {
					*boxed = native
				}
				return Discover{
					backend:      backend
					fontconfig:   FontconfigDiscovery.init()
					dwrite:       voidptr(boxed)
					dwrite_ready: true
				}
			}
		}
		// Cleanly fall back to Fontconfig+FreeType if DirectWrite is unavailable.
		return Discover{
			backend:    backend
			fontconfig: FontconfigDiscovery.init()
		}
	}
	if backend.has_fontconfig() {
		return Discover{
			backend:    backend
			fontconfig: FontconfigDiscovery.init()
		}
	}
	return Discover{
		backend: backend
	}
}

pub fn (self &Discover) using_directwrite() bool {
	return self.backend.has_directwrite() && self.dwrite_ready
}

pub fn (self &Discover) fallback_families_for(cp u32) []string {
	if self.backend.has_directwrite() {
		$if windows {
			if self.dwrite_ready && self.dwrite != unsafe { nil } {
				native := unsafe { &DWriteDiscovery(self.dwrite) }
				return native.fallback_families_for(cp)
			}
		}
		return dwrite_preferred_fallback_families(cp)
	}
	return []string{}
}

pub fn (mut self Discover) deinit() {
	if self.dwrite_ready {
		$if windows {
			if self.dwrite != unsafe { nil } {
				mut native := unsafe { &DWriteDiscovery(self.dwrite) }
				native.deinit()
				self.dwrite = unsafe { nil }
			}
		}
		self.dwrite_ready = false
		self.fontconfig.deinit()
		return
	}
	if self.backend.has_directwrite() || self.backend.has_fontconfig() {
		self.fontconfig.deinit()
	}
	// CoreText's source discovery object owns no persistent native state.
}

pub fn (self &Discover) discover_first(desc Descriptor) !DeferredFaceValue {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		return self.fontconfig.discover_first(desc)
	}
	mut it := self.discover(desc)!
	defer { it.deinit() }
	return it.next()
}

pub fn (self &Discover) discover(desc Descriptor) !DiscoverIterator {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		return DiscoverIterator{
			backend:    self.backend
			fontconfig: self.fontconfig.discover(desc)!
		}
	}
	if self.backend.has_coretext() {
		$if macos || ios {
			native := CoreTextDiscovery.init()
			iterator := native.discover(desc)!
			return DiscoverIterator{
				backend:  self.backend
				coretext: &CtDiscoverIterator{
					...iterator
				}
			}
		} $else {
			return error('CoreText discovery requires Darwin')
		}
	}
	return DiscoverIterator{
		backend: self.backend
	}
}

pub fn (self &Discover) discover_fallback_cached(desc Descriptor) ?DeferredFaceValue {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		return self.fontconfig.discover_fallback_cached(desc)
	}
	return none
}

pub fn (self &Discover) record_fallback_cache(desc Descriptor, face &DeferredFace) {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		self.fontconfig.record_fallback_cache(desc, face)
	}
}

pub fn (self &Discover) discover_fallback(mut collection Collection, desc Descriptor) !DiscoverIterator {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		return DiscoverIterator{
			backend:    self.backend
			fontconfig: self.fontconfig.discover_fallback(mut collection, desc)!
		}
	}
	if self.backend.has_coretext() {
		$if macos || ios {
			native := CoreTextDiscovery.init()
			iterator := native.discover_fallback(mut collection, desc)!
			return DiscoverIterator{
				backend:  self.backend
				coretext: &CtDiscoverIterator{
					...iterator
				}
			}
		} $else {
			return error('CoreText discovery requires Darwin')
		}
	}
	return DiscoverIterator{
		backend: self.backend
	}
}

pub struct DiscoverIterator {
mut:
	backend    Backend
	fontconfig FcDiscoverIterator
	coretext   voidptr = unsafe { nil }
}

pub fn (mut self DiscoverIterator) next() !DeferredFaceValue {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		return self.fontconfig.next()
	}
	if self.backend.has_coretext() {
		$if macos || ios {
			mut native := unsafe { &CtDiscoverIterator(self.coretext) }
			return native.next()
		} $else {
			return error('CoreText discovery requires Darwin')
		}
	}
	return DeferredFaceValue{}
}

pub fn (mut self DiscoverIterator) deinit() {
	if self.backend.has_fontconfig() || self.backend.has_directwrite() {
		self.fontconfig.deinit()
	}
	if self.backend.has_coretext() {
		$if macos || ios {
			if !isnil(self.coretext) {
				mut native := unsafe { &CtDiscoverIterator(self.coretext) }
				native.deinit()
				self.coretext = unsafe { nil }
			}
		}
	}
}
