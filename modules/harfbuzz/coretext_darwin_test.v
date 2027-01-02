module harfbuzz

import macos_bridge as macos

fn test_coretext_font_surface() {
	$if macos {
		name := macos.CFString.create_with_bytes('Monaco'.bytes(), .utf8, false)!
		defer { name.release() }
		descriptor := macos.CTFontDescriptor.create_with_name_and_size(name, 12)!
		defer { descriptor.release() }
		ct_font := macos.CTFont.create_with_descriptor(descriptor, 12)!
		defer { ct_font.release() }
		mut hb_font := Font.create_coretext(voidptr(ct_font))!
		assert hb_font.ptr != unsafe { nil }
		hb_font.destroy()
	}
}
