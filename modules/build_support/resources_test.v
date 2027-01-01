module build_support

import os

fn test_desktop_executable_value_handles_staging_and_target_prefixes() {
	assert desktop_executable_value(Config{
		prefix: '/home/runner/work/_temp/witty'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: '_temp/witty'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: '/tmp/witty-release'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: '/var/tmp/witty-stage'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: '/build/witty/pkg/stage/usr'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: '/build/witty/stage'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: 'C:\\Users\\runner\\AppData\\Local\\Temp\\witty-test'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix: 'C:\\Users\\runner\\AppData\\Local\\Temp'
	}) == 'witty'
	assert desktop_executable_value(Config{
		prefix:  '/app'
		flatpak: true
	}) == 'witty'

	assert desktop_executable_value(Config{
		prefix: '/usr'
	}) == '/usr/bin/witty'
	assert desktop_executable_value(Config{
		prefix: '/usr/local/'
	}) == '/usr/local/bin/witty'
	assert desktop_executable_value(Config{
		prefix: '/home/user/.local'
	}) == '/home/user/.local/bin/witty'
}

fn test_install_linux_resources_uses_relative_exec_for_tmp_prefix() ! {
	prefix := os.join_path(os.temp_dir(), 'witty-desktop-exec-${os.getpid()}')
	os.mkdir_all(prefix)!
	defer {
		os.rmdir_all(prefix) or {}
	}
	driver := Driver{
		cfg: Config{
			root:   @VMODROOT
			prefix: prefix
			target: Target{
				arch: 'x86_64'
				os:   'linux'
				abi:  'gnu'
			}
			mode:   .release_fast
		}
	}
	driver.install_linux_resources()!
	desktop := os.read_file(os.join_path(prefix, 'share', 'applications', 'com.witty_terminal.witty.desktop'))!
	desktop_norm := desktop.replace('\r\n', '\n')
	assert desktop_norm.contains('TryExec=witty\n')
	assert desktop_norm.contains('Exec=witty\n')
}
