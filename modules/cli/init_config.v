module cli

import configpkg
import os

pub struct InitConfigOptions {
pub mut:
	force  bool
	path   ?string
	stdout bool
}

pub fn (opts InitConfigOptions) deinit() {
	_ = opts
}

pub fn (opts InitConfigOptions) help() ! {
	_ = opts
	action_options_help()!
}

pub struct InitConfigResult {
pub:
	code   int
	output string
	errors string
}

// starter_config_text returns the documented starter config.witty content.
// All example settings remain commented out so Witty's platform defaults stay
// active until the user explicitly opts in.
pub fn starter_config_text() string {
	return '# Witty configuration file
#
# Witty ships with sensible defaults for every option, so all examples below
# are commented out. Uncomment and edit only the settings you want to override.
#
# Discover all options and defaults:
#   witty +show-config --default --docs
#
# Validate this file after editing:
#   witty +validate-config
#
# Browse installed fonts, themes, and keybinds:
#   witty +list-fonts
#   witty +list-themes
#   witty +list-keybinds
#
# Live reload:
#   Press Ctrl+Shift+, (Cmd+Shift+, on macOS), or send SIGUSR2 on Unix:
#     pkill -SIGUSR2 witty
#   Some options only apply to new windows or require a restart.
#
# Syntax notes:
#   - Simple key = value pairs (spacing around "=" is optional).
#   - Only full-line comments starting with "#" are supported.
#   - Inline comments after a value are treated as part of the value.
#   - An empty value (key =) resets that option to its default.

# Fonts
# font-family = JetBrains Mono
# Default font-size is 13 on macOS and 12 on Linux and other platforms.
# font-size = 12

# Theme and colors
# Run `witty +list-themes` to browse built-in theme names.
# theme = TokyoNight
# background = #11131a
# foreground = #eaeef7
# background-opacity = 1.0

# Window layout
# window-padding-x = 12
# window-padding-y = 10

# Scrollback buffer size in bytes (default: 10000000, about 10 MB)
# scrollback-limit = 10000000

# Shell integration (default: detect)
# Valid values: none, detect, bash, elvish, fish, nushell, zsh
# shell-integration = detect

# Windows default shell (optional; default detects pwsh.exe, powershell.exe, COMSPEC, cmd.exe)
# command = pwsh.exe
# command = powershell.exe
# command = wsl.exe
# command = cmd.exe

# Keybinds
# Run `witty +list-actions` to list available keybind actions.
# keybind = ctrl+shift+r=reload_config
# keybind = ctrl+shift+t=new_tab

# Optional included config files
# Prefix with "?" so missing files are silently skipped without errors.
# config-file = ?local.witty
# config-file = ?auto/theme.witty
'
}

fn parse_init_config_options(args []string) !InitConfigOptions {
	return parse_action_options[InitConfigOptions](args)
}

fn resolve_init_config_path(opts InitConfigOptions) !string {
	if custom_path := opts.path {
		if custom_path.len == 0 {
			return error('The --path flag requires a non-empty file path.')
		}
		return custom_path
	}
	return configpkg.preferred_default_file_path()!
}

// init_config_result handles `witty +init-config`. With `--stdout`, it returns
// the starter config without touching the filesystem. Otherwise it writes the
// starter config to `--path=<file>` or Witty's canonical user config path,
// refusing to overwrite an existing file unless `--force` is set.
pub fn init_config_result(args []string) !InitConfigResult {
	opts := parse_init_config_options(args)!
	content := starter_config_text()
	if opts.stdout {
		return InitConfigResult{
			code:   0
			output: content
		}
	}

	// cli_args.parse treats `--path=` as clearing an optional string to `none`,
	// which would silently fall back to the default config location.
	mut has_empty_path := false
	for arg in args {
		if arg == '--path=' {
			has_empty_path = true
		} else if arg.starts_with('--path=') {
			has_empty_path = false
		}
	}
	if has_empty_path {
		return InitConfigResult{
			code:   1
			errors: 'The --path flag requires a non-empty file path.\n'
		}
	}

	target_path := resolve_init_config_path(opts) or {
		return InitConfigResult{
			code:   1
			errors: '${err.msg()}\n'
		}
	}

	if os.is_dir(target_path) {
		return InitConfigResult{
			code:   1
			errors: 'Refusing to overwrite directory: ${target_path}\n'
		}
	}
	if os.exists(target_path) && !opts.force {
		return InitConfigResult{
			code:   1
			errors: 'Config file already exists: ${target_path}\nPass --force to overwrite it.\n'
		}
	}

	parent := os.dir(target_path)
	if parent.len > 0 && parent != '.' {
		os.mkdir_all(parent, mode: 0o755)!
	}
	os.write_file(target_path, content)!
	return InitConfigResult{
		code:   0
		output: '${target_path}\n'
	}
}

pub fn run_init_config(args []string) !int {
	result := init_config_result(args)!
	if result.output.len > 0 {
		print(result.output)
	}
	if result.errors.len > 0 {
		eprint(result.errors)
	}
	return result.code
}
