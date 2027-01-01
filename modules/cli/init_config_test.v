module cli

import configpkg
import os

fn test_init_config_creates_file_and_parent_dirs_via_path() {
	dir := os.join_path(os.temp_dir(), 'witty-cli-init-path-${os.getpid()}')
	os.rmdir_all(dir) or {}
	defer {
		os.rmdir_all(dir) or {}
	}
	target := os.join_path(dir, 'nested', 'witty', 'config.witty')
	result := init_config_result(['+init-config', '--path=${target}'])!
	assert result.code == 0
	assert result.output == '${target}\n'
	assert result.errors == ''
	assert os.is_file(target)
	assert os.read_file(target)! == starter_config_text()

	validated := validate_config(['--config-file=${target}'])!
	assert validated.code == 0
	assert validated.output == ''
}

fn test_init_config_creates_default_path_under_xdg_config_home() {
	$if !macos && !windows {
		dir := os.join_path(os.temp_dir(), 'witty-cli-init-xdg-${os.getpid()}')
		os.rmdir_all(dir) or {}
		defer {
			os.rmdir_all(dir) or {}
		}
		old_xdg := os.getenv_opt('XDG_CONFIG_HOME')
		os.setenv('XDG_CONFIG_HOME', dir, true)
		defer {
			if value := old_xdg {
				os.setenv('XDG_CONFIG_HOME', value, true)
			} else {
				os.unsetenv('XDG_CONFIG_HOME')
			}
		}

		expected := os.join_path(dir, 'witty', 'config.witty')
		result := init_config_result([])!
		assert result.code == 0
		assert result.output == '${expected}\n'
		assert os.is_file(expected)
		assert os.read_file(expected)! == starter_config_text()

		validated := validate_config(['--config-file=${expected}'])!
		assert validated.code == 0
		assert validated.output == ''
	}
}

fn test_init_config_refuses_overwrite_without_force_and_allows_force() {
	dir := os.join_path(os.temp_dir(), 'witty-cli-init-force-${os.getpid()}')
	os.rmdir_all(dir) or {}
	defer {
		os.rmdir_all(dir) or {}
	}
	target := os.join_path(dir, 'config.witty')
	os.mkdir_all(dir)!
	custom_content := 'font-size = 18\n'
	os.write_file(target, custom_content)!

	refused := init_config_result(['--path=${target}'])!
	assert refused.code == 1
	assert refused.output == ''
	assert refused.errors.contains(target)
	assert refused.errors.contains('--force')
	assert os.read_file(target)! == custom_content

	refused_explicit_false := init_config_result(['--path=${target}', '--force=false'])!
	assert refused_explicit_false.code == 1
	assert os.read_file(target)! == custom_content

	overwritten := init_config_result(['--path=${target}', '--force'])!
	assert overwritten.code == 0
	assert overwritten.output == '${target}\n'
	assert overwritten.errors == ''
	assert os.read_file(target)! == starter_config_text()
}

fn test_init_config_stdout_prints_without_creating_files() {
	dir := os.join_path(os.temp_dir(), 'witty-cli-init-stdout-${os.getpid()}')
	os.rmdir_all(dir) or {}
	defer {
		os.rmdir_all(dir) or {}
	}
	target := os.join_path(dir, 'should-not-exist', 'config.witty')
	result := init_config_result(['--stdout', '--path=${target}'])!
	assert result.code == 0
	assert result.output == starter_config_text()
	assert result.errors == ''
	assert !os.exists(dir)
}

fn test_init_config_rejects_directory_empty_path_and_unknown_options() {
	dir := os.join_path(os.temp_dir(), 'witty-cli-init-dir-${os.getpid()}')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir)!
	defer {
		os.rmdir_all(dir) or {}
	}
	old_xdg := os.getenv_opt('XDG_CONFIG_HOME')
	os.setenv('XDG_CONFIG_HOME', os.join_path(dir, 'xdg'), true)
	defer {
		if value := old_xdg {
			os.setenv('XDG_CONFIG_HOME', value, true)
		} else {
			os.unsetenv('XDG_CONFIG_HOME')
		}
	}

	dir_result := init_config_result(['--path=${dir}', '--force'])!
	assert dir_result.code == 1
	assert dir_result.errors.contains('directory')

	empty_path := init_config_result(['--path='])!
	assert empty_path.code == 1
	assert empty_path.errors.contains('--path')
	assert !os.exists(os.join_path(dir, 'xdg'))

	trailing_empty_path := init_config_result(['--path=${os.join_path(dir, 'a.witty')}', '--path='])!
	assert trailing_empty_path.code == 1
	assert trailing_empty_path.errors.contains('--path')
	assert !os.exists(os.join_path(dir, 'a.witty'))

	if _ := init_config_result(['--path', dir]) {
		assert false, 'action values must use --long=value syntax'
	} else {
		assert err.msg() == 'value required'
	}

	if _ := init_config_result(['--bogus']) {
		assert false, 'unknown flags must fail'
	} else {
		assert err.msg() == 'invalid field'
	}
}

fn test_init_config_starter_examples_validate_cleanly_through_configpkg() {
	text := starter_config_text()
	// Verify no em-dash or en-dash characters appear in generated starter config.
	assert !text.contains('\u2014')
	assert !text.contains('\u2013')
	assert text.contains('SIGUSR2')
	assert text.contains('config-file = ?')
	assert text.contains('font-family')
	assert text.contains('font-size')
	assert text.contains('theme')
	assert text.contains('background-opacity')
	assert text.contains('window-padding-x')
	assert text.contains('window-padding-y')
	assert text.contains('scrollback-limit')
	assert text.contains('shell-integration')

	// Validate raw starter config directly via configpkg.
	dir := os.join_path(os.temp_dir(), 'witty-cli-init-validate-${os.getpid()}')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir)!
	defer {
		os.rmdir_all(dir) or {}
	}
	raw_path := os.join_path(dir, 'config.witty')
	os.write_file(raw_path, text)!
	mut raw_cfg := configpkg.Config.default_config()
	raw_cfg.load_file(os.real_path(raw_path))!
	raw_cfg.load_recursive_files()!
	raw_cfg.finalize()!
	assert raw_cfg.diagnostics.len == 0

	// Validate uncommented example key-value lines (skipping `theme` because
	// built-in theme assets may not be installed in unit-test environments).
	mut example_lines := []string{}
	for line in text.split_into_lines() {
		if !line.starts_with('# ') {
			continue
		}
		candidate := line[2..]
		if !candidate.contains(' = ') || candidate.starts_with('theme = ') {
			continue
		}
		key := candidate.all_before(' = ')
		if configpkg.is_config_key(key) {
			example_lines << candidate
		}
	}
	assert example_lines.len >= 10
	uncommented_path := os.join_path(dir, 'examples.witty')
	os.write_file(uncommented_path, example_lines.join('\n') + '\n')!
	mut example_cfg := configpkg.Config.default_config()
	example_cfg.load_file(os.real_path(uncommented_path))!
	example_cfg.load_recursive_files()!
	example_cfg.finalize()!
	assert example_cfg.diagnostics.len == 0, '${example_cfg.diagnostics.map(it.format())}'
}

fn test_init_config_help_flag_requests_action_help() {
	for flag in ['--help', '-h'] {
		if _ := init_config_result([flag]) {
			assert false, 'init-config ${flag} must request action help'
		} else {
			assert is_action_help_requested(err)
		}
	}
}
