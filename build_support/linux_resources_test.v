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
				mode: mode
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
}
