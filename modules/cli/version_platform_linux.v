module cli

import sys_os

fn platform_version_lines() []string {
	kernel := sys_os.get_kernel_info() or { 'Kernel information unavailable' }
	return [
		'  - kernel version: ${kernel}',
		'  - desktop env   : ${sys_os.desktop_environment()}',
	]
}
