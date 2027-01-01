module configpkg

import cli_args
import internal_os
import os
import security

pub struct UntrustedConfigSource {
pub:
	path    string
	content []u8
	report  security.ConfigTrustReport
}

pub fn default_trusted_config_roots() []string {
	mut roots := []string{}
	if witty_cfg := internal_os.config(internal_os.Options{ subdir: 'witty' }) {
		if witty_cfg.len > 0 {
			roots << (security.canonicalize_path(witty_cfg) or { witty_cfg })
		}
	}
	if ghostty_cfg := internal_os.config(internal_os.Options{ subdir: 'ghostty' }) {
		if ghostty_cfg.len > 0 {
			roots << (security.canonicalize_path(ghostty_cfg) or { ghostty_cfg })
		}
	}
	roots << '/etc/witty'
	roots << '/etc/xdg/witty'
	$if macos {
		if app_support := internal_os.app_support_dir('') {
			trimmed := app_support.trim_string_right('/')
			if trimmed.len > 0 {
				roots << (security.canonicalize_path(trimmed) or { trimmed })
			}
		}
		if prev_support := internal_os.previous_app_support_dir('') {
			trimmed := prev_support.trim_string_right('/')
			if trimmed.len > 0 {
				roots << (security.canonicalize_path(trimmed) or { trimmed })
			}
		}
	}
	return roots
}

pub fn default_trust_store_path() !string {
	$if macos {
		return internal_os.app_support_dir('trusted.tsv')
	} $else {
		return internal_os.config(internal_os.Options{
			subdir: os.join_path('witty', 'trusted.tsv')
		})
	}
}

pub fn load_trust_store() security.TrustStore {
	path := default_trust_store_path() or { return security.TrustStore.new('') }
	return security.TrustStore.load(path) or { return security.TrustStore.new(path) }
}

pub fn (c &Config) has_untrusted_sources() bool {
	return c.untrusted_sources.len > 0
}

pub fn (c &Config) untrusted_summary() ?string {
	if c.untrusted_sources.len == 0 {
		return none
	}
	mut lines := []string{}
	mut paths := c.untrusted_sources.keys()
	paths.sort()
	for p in paths {
		src := c.untrusted_sources[p] or { continue }
		lines << '${src.path}:\n${src.report.summary()}'
	}
	return lines.join('\n\n')
}

struct ParsedTrustFields {
	command                            ?string
	initial_command                    ?string
	working_directory                  ?string
	custom_shaders                     []string
	shell_integration_override         ?string
	shell_integration_features_override ?string
	config_files                       []string
	env_keys                           []string
	input_entries                      int
	clipboard_read_allow               bool
	clipboard_write_allow              bool
}

fn parse_trust_fields(source_path string, content []u8) ParsedTrustFields {
	mut parsed := Config.default_config()
	body := content.bytestr()
	parsed.load_string_with_path(body, source_path)
	if source_path.len > 0 {
		parsed.expand_paths(os.dir(source_path)) or {}
	}

	mut si_override := ?string(none)
	mut sif_override := ?string(none)
	mut clip_read_allow := false
	mut clip_write_allow := false
	mut stripped := body
	if stripped.len >= 3 && stripped[0] == 0xef && stripped[1] == 0xbb && stripped[2] == 0xbf {
		stripped = stripped[3..]
	}
	mut iter := cli_args.LineIterator.new_with_path(stripped, source_path)
	for {
		arg := iter.next() or { break }
		if !arg.starts_with('--') {
			continue
		}
		kv := arg[2..]
		eq := kv.index_u8(`=`)
		if eq < 0 {
			continue
		}
		k := kv[..eq]
		v := kv[eq + 1..]
		if k == 'shell-integration' {
			si_override = v
		} else if k == 'shell-integration-features' {
			sif_override = v
		} else if k == 'clipboard-read' && v.trim_space() == 'allow' {
			clip_read_allow = true
		} else if k == 'clipboard-write' && v.trim_space() == 'allow' {
			clip_write_allow = true
		}
	}

	mut shaders := []string{}
	for s in parsed.custom_shader.items {
		shaders << match s {
			PathOptional { s.path }
			PathRequired { s.path }
		}
	}
	mut cfg_files := []string{}
	for cf in parsed.config_file.items {
		cfg_files << match cf {
			PathOptional { cf.path }
			PathRequired { cf.path }
		}
	}
	mut env_keys := parsed.env.entries.map(it.key)
	env_keys.sort()

	return ParsedTrustFields{
		command:                             if cmd := parsed.command { cmd.string_val() } else { none }
		initial_command:                     if cmd := parsed.initial_command { cmd.string_val() } else { none }
		working_directory:                   parsed.working_directory
		custom_shaders:                      shaders
		shell_integration_override:          si_override
		shell_integration_features_override: sif_override
		config_files:                        cfg_files
		env_keys:                            env_keys
		input_entries:                       parsed.input.items.len
		clipboard_read_allow:                clip_read_allow
		clipboard_write_allow:               clip_write_allow
	}
}

fn build_trust_input_from_fields(source_path string, content []u8, from_untrusted_workspace bool, f ParsedTrustFields) security.ConfigTrustInput {
	effective_si := if si := f.shell_integration_override {
		if !from_untrusted_workspace && si.trim_space() == 'none' {
			?string(none)
		} else {
			?string(si)
		}
	} else {
		?string(none)
	}
	return security.ConfigTrustInput{
		source_path:                         source_path
		source_content:                      content
		from_untrusted_workspace:            from_untrusted_workspace
		command:                             f.command
		initial_command:                     f.initial_command
		working_directory:                   f.working_directory
		custom_shaders:                      f.custom_shaders
		shell_integration_override:          effective_si
		shell_integration_features_override: f.shell_integration_features_override
		config_files:                        f.config_files
		env_keys:                            f.env_keys
	}
}

fn (mut c Config) apply_safe_only_string(content string, path string) {
	mut body := content
	if body.len >= 3 && body[0] == 0xef && body[1] == 0xbb && body[2] == 0xbf {
		body = body[3..]
	}
	mut iter := cli_args.LineIterator.new_with_path(body, path)
	for {
		arg := iter.next() or { break }
		if !arg.starts_with('--') {
			c.diagnostics << Diagnostic{
				location: iter.location()
				key:      arg
				message:  'invalid field'
			}
			continue
		}
		kv := arg[2..]
		eq := kv.index_u8(`=`)
		key := if eq >= 0 { kv[..eq] } else { kv }
		if security.is_sensitive_config_key(key)
			|| (key in ['clipboard-read', 'clipboard-write'] && eq >= 0
			&& kv[eq + 1..].trim_space() == 'allow') {
			continue
		}
		if eq >= 0 {
			c.apply_kv_with_context(key, kv[eq + 1..], true, iter.location())
		} else {
			c.apply_kv_with_context(key, '', false, iter.location())
		}
	}
}

// load_workspace_file loads a directory-local or workspace configuration file
// under strict trust enforcement. Sensitive execution keys (command,
// initial-command, working-directory, custom-shader, shell-integration,
// config-file, input, env) are gated until approved in TrustStore.
pub fn (mut c Config) load_workspace_file(path string, store &security.TrustStore, trusted_roots []string) !security.ConfigTrustReport {
	canon_path := security.canonicalize_path(path)!
	content_str := os.read_file(canon_path)!
	content := content_str.bytes()
	fields := parse_trust_fields(canon_path, content)
	input := build_trust_input_from_fields(canon_path, content, true, fields)
	mut report := security.validate_config_trust(input, store, trusted_roots)
	if (fields.input_entries > 0 || fields.clipboard_read_allow || fields.clipboard_write_allow)
		&& !store.is_config_trusted(canon_path, content)
		&& !security.is_path_within_trusted_roots(canon_path, trusted_roots)
		&& !store.is_path_trusted(canon_path) {
		mut issues := report.issues.clone()
		if fields.input_entries > 0 {
			issues << security.UntrustedConfigIssue{
				key:    'input'
				value:  '${fields.input_entries} entries'
				reason: 'untrusted config cannot inject startup PTY input without approval'
			}
		}
		if fields.clipboard_read_allow {
			issues << security.UntrustedConfigIssue{
				key:    'clipboard-read'
				value:  'allow'
				reason: 'untrusted config cannot silently allow clipboard reads without approval'
			}
		}
		if fields.clipboard_write_allow {
			issues << security.UntrustedConfigIssue{
				key:    'clipboard-write'
				value:  'allow'
				reason: 'untrusted config cannot force clipboard-write=allow without approval'
			}
		}
		report = security.ConfigTrustReport{
			decision: .prompt_required
			trusted:  false
			issues:   issues
		}
	}

	if report.trusted {
		c.loaded_sources[canon_path] = content
		c.load_string_with_path(content_str, canon_path)
		c.expand_paths(os.dir(canon_path))!
		return report
	}

	c.untrusted_sources[canon_path] = UntrustedConfigSource{
		path:    canon_path
		content: content
		report:  report
	}
	c.apply_safe_only_string(content_str, canon_path)
	c.add_diagnostic('untrusted workspace config "${canon_path}" requires trust approval before executing gated options')
	return report
}

pub struct WorkspaceConfigDiscovery {
pub:
	found  bool
	report security.ConfigTrustReport
}

// discover_and_load_workspace_config inspects cwd for a local workspace
// config (.witty/config.witty or .witty.conf) and loads it with trust gating.
pub fn (mut c Config) discover_and_load_workspace_config(cwd string, store &security.TrustStore, trusted_roots []string) !WorkspaceConfigDiscovery {
	if cwd.len == 0 {
		return WorkspaceConfigDiscovery{}
	}
	canon_cwd := security.canonicalize_path(cwd) or { return WorkspaceConfigDiscovery{} }
	for rel in [os.join_path('.witty', 'config.witty'), '.witty.conf'] {
		candidate := os.join_path(canon_cwd, rel)
		if os.is_file(candidate) {
			report := c.load_workspace_file(candidate, store, trusted_roots)!
			return WorkspaceConfigDiscovery{
				found:  true
				report: report
			}
		}
	}
	return WorkspaceConfigDiscovery{}
}

fn (mut c Config) gate_sensitive_fields_from_untrusted(fields ParsedTrustFields) {
	if fields.command != none {
		c.command = none
	}
	if fields.initial_command != none {
		c.initial_command = none
	}
	if fields.working_directory != none {
		c.working_directory = none
	}
	if fields.custom_shaders.len > 0 {
		c.custom_shader = RepeatablePath{}
	}
	if fields.shell_integration_override != none {
		c.shell_integration = .detect
	}
	if fields.shell_integration_features_override != none {
		c.shell_integration_features = ShellIntegrationFeatures{}
	}
	if fields.input_entries > 0 {
		c.input = RepeatableReadableIO{}
	}
	if fields.clipboard_read_allow && c.clipboard_read != .deny {
		c.clipboard_read = .ask
	}
	if fields.clipboard_write_allow && c.clipboard_write != .deny {
		c.clipboard_write = .ask
	}
	for env_key in fields.env_keys {
		for i := c.env.entries.len - 1; i >= 0; i-- {
			if c.env.entries[i].key == env_key {
				c.env.entries.delete(i)
			}
		}
	}
}

fn (mut c Config) record_cli_config_files(pre_cli_count int) {
	start := if c.config_file.items.len < pre_cli_count { 0 } else { pre_cli_count }
	for i in start .. c.config_file.items.len {
		raw_path := match c.config_file.items[i] {
			PathOptional { c.config_file.items[i].path }
			PathRequired { c.config_file.items[i].path }
		}
		if raw_path.len == 0 {
			continue
		}
		c.cli_config_files[raw_path] = true
		if canon := security.canonicalize_path(raw_path) {
			c.cli_config_files[canon] = true
		}
	}
}

fn (c &Config) is_explicit_cli_config_source(raw_path string, canon_path string) bool {
	return (c.cli_config_files[raw_path] or { false })
		|| (c.cli_config_files[canon_path] or { false })
}

// trusted_clipboard_deny_flags inspects all trusted loaded sources to determine
// whether a trusted config explicitly set clipboard-read=deny or
// clipboard-write=deny prior to untrusted overrides.
fn (c &Config) trusted_clipboard_deny_flags(store &security.TrustStore, trusted_roots []string) (bool, bool) {
	mut trusted_cfg := Config.default_config()
	mut paths := c.loaded_sources.keys()
	paths.sort()
	for raw_path in paths {
		content := c.loaded_sources[raw_path] or { continue }
		canon_path := security.canonicalize_path(raw_path) or { raw_path }
		is_trusted_source := security.is_path_within_trusted_roots(canon_path, trusted_roots)
			|| store.is_path_trusted(canon_path)
			|| store.is_config_trusted(canon_path, content)
			|| c.is_explicit_cli_config_source(raw_path, canon_path)
		if !is_trusted_source {
			continue
		}
		trusted_cfg.load_string_with_path(content.bytestr(), canon_path)
	}
	return trusted_cfg.clipboard_read == .deny, trusted_cfg.clipboard_write == .deny
}

// apply_trust_gate checks all file sources loaded into Config against store
// and trusted_roots, stripping sensitive overrides from untrusted sources.
pub fn (mut c Config) apply_trust_gate(store &security.TrustStore, trusted_roots []string) []UntrustedConfigSource {
	mut gated := []UntrustedConfigSource{}
	mut paths := c.loaded_sources.keys()
	paths.sort()
	mut checked_trusted_deny := false
	mut trusted_read_deny := false
	mut trusted_write_deny := false
	for raw_path in paths {
		content := c.loaded_sources[raw_path] or { continue }
		canon_path := security.canonicalize_path(raw_path) or { raw_path }
		if security.is_path_within_trusted_roots(canon_path, trusted_roots)
			|| store.is_path_trusted(canon_path)
			|| store.is_config_trusted(canon_path, content)
			|| c.is_explicit_cli_config_source(raw_path, canon_path) {
			continue
		}
		fields := parse_trust_fields(canon_path, content)
		input := build_trust_input_from_fields(canon_path, content, false, fields)
		mut report := security.validate_config_trust(input, store, trusted_roots)
		if (fields.input_entries > 0 || fields.clipboard_read_allow || fields.clipboard_write_allow)
			&& !store.is_config_trusted(canon_path, content) {
			mut issues := report.issues.clone()
			if fields.input_entries > 0 {
				issues << security.UntrustedConfigIssue{
					key:    'input'
					value:  '${fields.input_entries} entries'
					reason: 'untrusted config cannot inject startup PTY input without approval'
				}
			}
			if fields.clipboard_read_allow {
				issues << security.UntrustedConfigIssue{
					key:    'clipboard-read'
					value:  'allow'
					reason: 'untrusted config cannot silently allow clipboard reads without approval'
				}
			}
			if fields.clipboard_write_allow {
				issues << security.UntrustedConfigIssue{
					key:    'clipboard-write'
					value:  'allow'
					reason: 'untrusted config cannot force clipboard-write=allow without approval'
				}
			}
			report = security.ConfigTrustReport{
				decision: .prompt_required
				trusted:  false
				issues:   issues
			}
		}
		if report.trusted && fields.input_entries == 0 && !fields.clipboard_read_allow
			&& !fields.clipboard_write_allow {
			continue
		}
		if fields.clipboard_read_allow || fields.clipboard_write_allow {
			if !checked_trusted_deny {
				trusted_read_deny, trusted_write_deny = c.trusted_clipboard_deny_flags(store,
					trusted_roots)
				checked_trusted_deny = true
			}
			if fields.clipboard_read_allow && trusted_read_deny {
				c.clipboard_read = .deny
			}
			if fields.clipboard_write_allow && trusted_write_deny {
				c.clipboard_write = .deny
			}
		}
		c.gate_sensitive_fields_from_untrusted(fields)
		src := UntrustedConfigSource{
			path:    canon_path
			content: content
			report:  report
		}
		c.untrusted_sources[canon_path] = src
		gated << src
		c.add_diagnostic('untrusted config "${canon_path}" gated sensitive options pending approval')
	}
	return gated
}

fn (mut c Config) apply_default_trust_gate() {
	store := load_trust_store()
	roots := default_trusted_config_roots()
	_ = c.apply_trust_gate(&store, roots)
}
