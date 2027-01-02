module apprt

import internal_os
import os

// resources_dir is the resource-directory export shared by the merged
// browser, none, and embedded runtimes. It checks WITTY_RESOURCES_DIR
// first and preserves GHOSTTY_RESOURCES_DIR as a documented legacy fallback.
pub fn resources_dir() internal_os.ResourcesDir {
	$if !debug {
		if dir := os.getenv_opt('WITTY_RESOURCES_DIR') {
			if dir.len > 0 {
				return internal_os.ResourcesDir{
					app_path: dir
				}
			}
		}
		return internal_os.resources_dir()
	} $else {
		detected := internal_os.resources_dir()
		if app_path := detected.app() {
			ghostty_env := os.getenv_opt('GHOSTTY_RESOURCES_DIR') or { '' }
			if ghostty_env.len > 0 && app_path == ghostty_env {
				if witty_dir := os.getenv_opt('WITTY_RESOURCES_DIR') {
					if witty_dir.len > 0 {
						return internal_os.ResourcesDir{
							app_path: witty_dir
						}
					}
				}
			}
			return detected
		}
		if witty_dir := os.getenv_opt('WITTY_RESOURCES_DIR') {
			if witty_dir.len > 0 {
				return internal_os.ResourcesDir{
					app_path: witty_dir
				}
			}
		}
		return detected
	}
}
