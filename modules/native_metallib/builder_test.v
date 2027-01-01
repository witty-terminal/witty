module native_metallib

import os

// The builder joins paths with the host separator.
fn repo_path(parts ...string) string {
	return os.join_path('/repo', ...parts)
}

fn test_metallib_build_preserves_source_sdk_and_minimum_version_mapping() {
	ir := repo_path('.witty-build', 'native', 'witty.ir')
	mac := create('/repo', Options{ os_tag: 'macos' })?
	assert mac.compile_args == ['-sdk', 'macosx', 'metal', '-o', ir, '-c',
		repo_path('modules', 'renderer', 'shaders.metal'), '-mmacos-version-min=10.14']
	assert mac.archive_args == ['-sdk', 'macosx', 'metallib', '-o',
		repo_path('.witty-build', 'native', 'witty.metallib'), ir]
	simulator := create('/repo', Options{ os_tag: 'ios', simulator: true, minimum_version: '15.0', sources: ['custom.metal'] })?
	assert simulator.compile_args == ['-sdk', 'iphoneos', 'metal', '-o', ir, '-c', 'custom.metal',
		'-mios-simulator-version-min=15.0']
	device := create('/repo', Options{ os_tag: 'ios' })?
	assert device.compile_args.last() == '-mios-version-min=11.0'
	assert create('/repo', Options{ os_tag: 'linux' }) == none
}
