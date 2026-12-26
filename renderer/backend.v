module renderer

// Possible renderer backend implementations, used for build options.
pub enum Backend as u8 {
	opengl
	metal
	webgl
	software
}

// Returns the default backend for the current platform.
pub fn Backend.default_() Backend {
	$if vinix ? {
		return .software
	} $else $if wasm32 {
		return .webgl
	} $else $if macos {
		return .metal
	} $else $if ios {
		return .metal
	} $else {
		return .opengl
	}
}

pub fn Backend.selected_() Backend {
	$if vinix ? || renderer_software ? { return .software }
	$if renderer_opengl ? { return .opengl }
	$if renderer_metal ? { return .metal }
	$if renderer_webgl ? { return .webgl }
	return Backend.default_()
}
