module font

$if linux && !vinix ? {
	#include "@VMODROOT/modules/font/linux_text_scale.h"

	fn C.witty_linux_text_scaling_factor_cached() f64
	fn C.witty_linux_text_scaling_factor_refresh() f64
	fn C.witty_linux_sanitize_text_scale(value f64) f64
	fn C.witty_linux_parse_text_scale_dbus_body(body &u8, body_len u32, out_ok &i32) f64
}

// linux_text_scaling_factor returns the cached desktop text-scaling-factor
// (org.gnome.desktop.interface text-scaling-factor via xdg-desktop-portal)
// on Linux, or 1.0 on other platforms / when unavailable.
pub fn linux_text_scaling_factor() f32 {
	$if linux && !vinix ? {
		return f32(C.witty_linux_text_scaling_factor_cached())
	} $else {
		return f32(1.0)
	}
}

// refresh_linux_text_scaling_factor re-queries xdg-desktop-portal and updates
// the cached text-scaling-factor on Linux (called on config reload / SIGUSR2).
pub fn refresh_linux_text_scaling_factor() f32 {
	$if linux && !vinix ? {
		return f32(C.witty_linux_text_scaling_factor_refresh())
	} $else {
		return f32(1.0)
	}
}
