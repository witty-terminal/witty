module build_support

import os

const png_magic = [u8(0x89), `P`, `N`, `G`, `\r`, `\n`, 0x1a, `\n`]

fn assert_valid_png_file(path string) ! {
	data := os.read_bytes(path)!
	assert data.len > 24, 'PNG file is too small: ${path}'
	assert data[..8] == png_magic, 'invalid PNG header: ${path}'
}

fn test_linux_desktop_and_hicolor_icons_install() ! {
	prefix := os.join_path(os.temp_dir(), 'witty-linux-resources-${os.getpid()}')
	os.mkdir_all(prefix)!
	defer { os.rmdir_all(prefix) or {} }

	for mode, expected_id in {
		Mode.release_fast: 'com.witty_terminal.witty'
		Mode.debug:        'com.witty_terminal.witty-debug'
	} {
		driver := Driver{
			cfg: Config{
				root:   @VMODROOT
				prefix: prefix
				target: Target{
					arch: 'x86_64'
					os:   'linux'
					abi:  'gnu'
				}
				mode:    mode
				version: '0.0.15'
			}
		}
		driver.install_linux_resources()!

		desktop_path := os.join_path(prefix, 'share', 'applications', '${expected_id}.desktop')
		desktop := os.read_file(desktop_path)!
		assert desktop.contains('Icon=com.witty_terminal.witty\n')
		assert desktop.contains('StartupWMClass=${expected_id}\n')

		metainfo_path := os.join_path(prefix, 'share', 'metainfo', '${expected_id}.metainfo.xml')
		assert os.is_file(metainfo_path)
	}

	for size in ['16x16', '16x16@2', '32x32', '48x48', '64x64', '128x128', '256x256', '512x512',
		'1024x1024'] {
		icon_path := os.join_path(prefix, 'share', 'icons', 'hicolor', size, 'apps',
			'com.witty_terminal.witty.png')
		assert_valid_png_file(icon_path)!
	}

	svg_path := os.join_path(prefix, 'share', 'icons', 'hicolor', 'scalable', 'apps',
		'com.witty_terminal.witty.svg')
	svg := os.read_file(svg_path)!
	assert svg.contains('<svg') && svg.contains('</svg>')
	assert svg.contains('width="64"') && svg.contains('height="64"')

	metainfo_release := os.read_file(os.join_path(prefix, 'share', 'metainfo',
		'com.witty_terminal.witty.metainfo.xml'))!
	assert metainfo_release.contains('<releases>')
	assert !metainfo_release.contains('@VERSION@')
	assert !metainfo_release.contains('@RELEASE_TYPE@')
	assert !metainfo_release.contains('@RELEASE_DATE@')
	assert metainfo_release.contains('date="')

	dolphin_path := os.join_path(prefix, 'share', 'kio', 'servicemenus',
		'com.witty_terminal.witty.desktop')
	assert os.is_file(dolphin_path)
	$if !windows {
		assert (os.stat(dolphin_path)!.mode & 0o777) == 0o644
	}
	for unit in ['witty-server.service', 'witty-server.socket'] {
		unit_path := os.join_path(prefix, 'lib', 'systemd', 'user', unit)
		assert os.is_file(unit_path)
		$if !windows {
			assert (os.stat(unit_path)!.mode & 0o777) == 0o644
		}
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
			mode: .release_fast
		}
	}
	driver.install_licenses()!
	assert os.is_file(os.join_path(prefix, 'share', 'licenses', 'witty', 'LICENSE'))
	assert os.is_file(os.join_path(prefix, 'share', 'licenses', 'witty', 'NOTICE'))
}
