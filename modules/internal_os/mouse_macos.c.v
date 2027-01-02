module internal_os

import log

#flag darwin -framework AppKit

#flag darwin -lobjc

#insert "@VMODROOT/modules/internal_os/mouse_darwin.h"

fn C.witty_internal_os_click_interval(value &u32) int

// click_interval returns the system-configured double-click interval in
// milliseconds. This is the macOS branch of os.mouse.clickInterval.
pub fn click_interval() ?u32 {
	mut interval := u32(0)
	if C.witty_internal_os_click_interval(&interval) == 0 {
		log.error("NSEvent class not found. Can't get click interval.")
		return none
	}
	return interval
}

fn C.witty_current_scroll(x &f64, y &f64) int

// current_scroll returns AppKit points for precise devices and lines for wheels.
pub fn current_scroll() ?(f64, f64, bool) {
	mut x, mut y := 0.0, 0.0
	precision := C.witty_current_scroll(&x, &y)
	if precision < 0 {
		return none
	}
	return x, y, precision != 0
}
