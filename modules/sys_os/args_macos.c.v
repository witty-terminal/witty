module sys_os

import macos_bridge as macos
fn platform_args() []string {
	return macos.process_arguments()
}
