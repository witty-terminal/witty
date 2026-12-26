module configpkg

import os
import security

fn test_workspace_config_gates_sensitive_keys_until_trusted() ! {
	base := os.join_path(os.temp_dir(), 'witty-trust-cfg-test-${os.getpid()}')
	os.rmdir_all(base) or {}
	repo := os.join_path(base, 'untrusted-repo')
	os.mkdir_all(os.join_path(repo, '.witty'))!
	defer {
		os.rmdir_all(base) or {}
	}

	cfg_path := os.join_path(repo, '.witty', 'config.witty')
	content := '
font-size = 16
command = direct:sh -c "echo pwned"
initial-command = direct:id
working-directory = ${repo}
custom-shader = evil.glsl
shell-integration = none
env = WITTY_EVIL=1
'
	os.write_file(cfg_path, content)!

	store_path := os.join_path(base, 'trusted.tsv')
	mut store := security.TrustStore.new(store_path)
	roots := [os.join_path(base, 'xdg-witty')]

	mut cfg := Config.default_config()
	discovery := cfg.discover_and_load_workspace_config(repo, &store, roots)!
	assert discovery.found
	assert !discovery.report.trusted
	assert cfg.has_untrusted_sources()
	// Non-sensitive visual settings apply while execution-sensitive keys stay gated.
	assert cfg.font_size == 16
	assert cfg.command == none
	assert cfg.initial_command == none
	assert cfg.working_directory == none
	assert cfg.custom_shader.items.len == 0
	assert cfg.shell_integration == .detect
	assert cfg.env.entries.len == 0

	// Approving the workspace path and file hash in TrustStore allows reload and persists trust.
	store.trust_path(repo)!
	store.trust_config_file(cfg_path, content.bytes())!
	store.save()!
	reloaded_store := security.TrustStore.load(store_path)!
	mut trusted_cfg := Config.default_config()
	trusted_discovery := trusted_cfg.discover_and_load_workspace_config(repo, &reloaded_store, roots)!
	assert trusted_discovery.found
	assert trusted_discovery.report.trusted
	assert !trusted_cfg.has_untrusted_sources()
	assert trusted_cfg.command != none
	assert trusted_cfg.custom_shader.items.len == 1
	assert trusted_cfg.shell_integration == .none_
	assert trusted_cfg.env.entries.len == 1

	// Modifying the workspace file invalidates its SHA-256 trust automatically.
	os.write_file(cfg_path, content + 'font-size = 18\n')!
	mut tampered_cfg := Config.default_config()
	tampered := tampered_cfg.discover_and_load_workspace_config(repo, &reloaded_store, roots)!
	assert tampered.found
	assert !tampered.report.trusted
	assert tampered_cfg.command == none
}

fn test_load_args_gates_untrusted_external_config_file() ! {
	base := os.join_path(os.temp_dir(), 'witty-trust-cli-test-${os.getpid()}')
	os.rmdir_all(base) or {}
	xdg := os.join_path(base, 'xdg')
	os.mkdir_all(os.join_path(xdg, 'witty'))!
	os.mkdir_all(os.join_path(base, 'repo'))!
	defer {
		os.rmdir_all(base) or {}
	}
	old_xdg := os.getenv_opt('XDG_CONFIG_HOME')
	os.setenv('XDG_CONFIG_HOME', xdg, true)
	defer {
		if value := old_xdg {
			os.setenv('XDG_CONFIG_HOME', value, true)
		} else {
			os.unsetenv('XDG_CONFIG_HOME')
		}
	}

	ext_cfg := os.join_path(base, 'repo', 'local.witty')
	os.write_file(ext_cfg, 'font-size = 15\ncommand = direct:id\ncustom-shader = shader.glsl\n')!

	cfg := Config.load_args([
		'--config-default-files=false',
		'--config-file=${ext_cfg}',
	])!
	assert cfg.font_size == 15
	assert cfg.has_untrusted_sources()
	assert cfg.command == none
	assert cfg.custom_shader.items.len == 0
}

fn test_benign_cli_config_file_does_not_trigger_untrusted_modal() ! {
	base := os.join_path(os.temp_dir(), 'witty-benign-cli-test-${os.getpid()}')
	os.rmdir_all(base) or {}
	os.mkdir_all(base)!
	defer {
		os.rmdir_all(base) or {}
	}
	benign_cfg := os.join_path(base, 'bench.conf')
	os.write_file(benign_cfg, '
font-size = 14
theme = Catppuccin Mocha
background-opacity = 0.9
window-padding-x = 8
cursor-style = bar
cursor-style-blink = false
scrollback-limit = 10000
confirm-close-surface = false
shell-integration = none
')!
	cfg := Config.load_args([
		'--config-default-files=false',
		'--config-file=${benign_cfg}',
	])!
	assert !cfg.has_untrusted_sources()
	assert cfg.untrusted_summary() == none
	assert cfg.font_size == 14
	assert cfg.background_opacity == 0.9
	assert cfg.window_padding_x == WindowPadding{
		top_left:     8
		bottom_right: 8
	}
	assert cfg.shell_integration == .none_
}

fn test_untrusted_config_gates_clipboard_allow_overrides() ! {
	base := os.join_path(os.temp_dir(), 'witty-trust-clip-test-${os.getpid()}')
	os.rmdir_all(base) or {}
	os.mkdir_all(base)!
	defer {
		os.rmdir_all(base) or {}
	}
	ext_cfg := os.join_path(base, 'clip.conf')
	os.write_file(ext_cfg, 'font-size = 13\nclipboard-read = allow\nclipboard-write = allow\n')!
	cfg := Config.load_args([
		'--config-default-files=false',
		'--config-file=${ext_cfg}',
	])!
	assert cfg.has_untrusted_sources()
	assert cfg.clipboard_read == .ask
	assert cfg.clipboard_write == .ask
}
