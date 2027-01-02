module internal_os

// OpenUrlKind identifies the type of data at a URL. Ghostty declares this as
// apprt.action.OpenUrl.Kind with c_int backing; placing it in internal_os lets
// both internal_os and apprt share the exact type without an import cycle.
pub enum OpenUrlKind as i32 {
	unknown
	text
	html
}
