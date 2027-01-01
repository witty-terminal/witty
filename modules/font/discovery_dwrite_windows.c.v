module font

$if windows {
	#flag windows -DNTDDI_VERSION=0x0A000006
	#include "@VMODROOT/modules/font/dwrite_bridge.h"

	fn C.witty_dwrite_is_available() int
	fn C.witty_dwrite_factory_create() voidptr
	fn C.witty_dwrite_release(obj voidptr)

	// DWriteDiscovery wraps IDWriteFactory on Windows for DirectWrite font
	// availability checks and system fallback selection.
	pub struct DWriteDiscovery {
	mut:
		factory voidptr = unsafe { nil }
	}

	pub fn DWriteDiscovery.is_available() bool {
		return C.witty_dwrite_is_available() != 0
	}

	pub fn DWriteDiscovery.init() !DWriteDiscovery {
		factory := C.witty_dwrite_factory_create()
		if factory == unsafe { nil } {
			return error('DirectWrite factory unavailable')
		}
		return DWriteDiscovery{
			factory: factory
		}
	}

	pub fn (mut d DWriteDiscovery) deinit() {
		if d.factory != unsafe { nil } {
			C.witty_dwrite_release(d.factory)
			d.factory = unsafe { nil }
		}
	}

	pub fn (d &DWriteDiscovery) fallback_families_for(cp u32) []string {
		_ = d
		return dwrite_preferred_fallback_families(cp)
	}
}
