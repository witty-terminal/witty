module a11y

$if !windows && !(linux && !vinix ?) {
	pub fn detect_platform_preferences() Preferences {
		return Preferences{}
	}
}
