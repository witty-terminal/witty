module security

import crypto.sha256
import os
import strings

pub enum TrustDecision as u8 {
	trusted
	untrusted
	prompt_required
}

pub enum TrustRiskLevel as u8 {
	safe
	requires_trust
}

pub struct UntrustedConfigIssue {
pub:
	key    string
	value  string
	reason string
	risk   TrustRiskLevel = .requires_trust
}

pub struct ConfigTrustInput {
pub:
	source_path                         string
	source_content                      []u8
	from_untrusted_workspace            bool
	command                             ?string
	initial_command                     ?string
	working_directory                   ?string
	custom_shaders                      []string
	shell_integration_override          ?string
	shell_integration_features_override ?string
	config_files                        []string
	env_keys                            []string
}

pub struct ConfigTrustReport {
pub:
	decision TrustDecision
	trusted  bool
	issues   []UntrustedConfigIssue
}

pub fn (r ConfigTrustReport) summary() string {
	if r.trusted {
		return 'trusted'
	}
	mut sb := strings.new_builder(128)
	sb.write_string('untrusted configuration requires explicit approval:')
	for issue in r.issues {
		sb.write_string('\n- ${issue.key}: ${issue.reason}')
	}
	return sb.str()
}

// is_sensitive_config_key returns true if the configuration key can execute
// commands, alter working directories, inject shell behavior, or load shaders
// or nested configuration files.
pub fn is_sensitive_config_key(key string) bool {
	return key in [
		'command',
		'initial-command',
		'working-directory',
		'custom-shader',
		'shell-integration',
		'shell-integration-features',
		'config-file',
		'input',
		'env',
	]
}

fn reject_path_control_bytes(path string) ! {
	for b in path.bytes() {
		if b == 0 || b == `\n` || b == `\r` || b == `\t` {
			return error('path contains disallowed control byte 0x${b:02x}')
		}
	}
}

// canonicalize_path resolves symlinks on the longest existing ancestor and
// normalizes '.' and '..' components without allowing NUL or record-delimiter
// control bytes. On Windows, separators normalize to forward slashes with
// trailing slashes trimmed while preserving drive roots ('C:/') and UNC ('//').
// On POSIX platforms, literal backslashes in filenames are preserved.
pub fn canonicalize_path(raw_path string) !string {
	if raw_path.len == 0 {
		return error('empty path')
	}
	reject_path_control_bytes(raw_path)!
	abs := $if windows {
		os.abs_path(raw_path)
	} $else {
		if raw_path.starts_with('/') {
			raw_path
		} else {
			base_wd := os.getwd()
			if base_wd == '/' { '/' + raw_path } else { base_wd + '/' + raw_path }
		}
	}
	if os.exists(abs) {
		resolved := os.real_path(abs)
		if resolved.len == 0 {
			return error('failed to canonicalize path')
		}
		reject_path_control_bytes(resolved)!
		return trim_trailing_slash(normalize_windows_separators(resolved))
	}
	mut cur := abs
	mut tail := []string{}
	for cur.len > 1 && !is_windows_drive_root(cur) && !is_unc_root(cur) && !os.exists(cur) {
		base := os.base(cur)
		mut parent := os.dir(cur)
		$if windows {
			if parent.len == 2 && is_ascii_alpha(parent[0]) && parent[1] == `:` {
				parent = parent + os.path_separator
			}
		}
		if base.len > 0 && base != '.' {
			if base == '..' {
				return error('unresolvable parent traversal in path')
			}
			tail << base
		}
		if parent == cur || parent == '.' {
			break
		}
		if (cur.starts_with('\\\\') || cur.starts_with('//'))
			&& (parent == '\\' || parent == '/') {
			cur = cur[..2]
			break
		}
		cur = parent
	}
	mut base_real := if os.exists(cur) { os.real_path(cur) } else { cur }
	base_real = trim_trailing_slash(normalize_windows_separators(base_real))
	for i := tail.len - 1; i >= 0; i-- {
		seg := tail[i]
		if base_real.ends_with('/') {
			base_real += seg
		} else {
			base_real += '/' + seg
		}
	}
	reject_path_control_bytes(base_real)!
	return trim_trailing_slash(normalize_windows_separators(base_real))
}

fn is_ascii_alpha(ch u8) bool {
	return (ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`)
}

fn is_windows_drive_root(path string) bool {
	return path.len == 3 && is_ascii_alpha(path[0]) && path[1] == `:` && path[2] in [`/`, `\\`]
}

fn is_unc_root(path string) bool {
	return path == '//' || path == '\\\\'
}

fn is_windows_style_path(path string) bool {
	return (path.len >= 3 && is_ascii_alpha(path[0]) && path[1] == `:` && path[2] in [`/`, `\\`])
		|| path.starts_with('\\\\')
}

fn normalize_windows_separators(path string) string {
	$if windows {
		return path.replace('\\', '/')
	} $else {
		return path
	}
}

fn normalize_path_key(path string) string {
	$if windows {
		return path.replace('\\', '/').to_lower()
	} $else {
		return path
	}
}

// trim_trailing_slash removes redundant trailing path separators while
// preserving native internal separators, '/', UNC prefixes ('//' / '\\'),
// and Windows drive roots ('C:/' / 'C:\').
fn trim_trailing_slash(path string) string {
	if path.len <= 1 {
		return path
	}
	mut out := path
	strip_backslash := $if windows { true } $else { is_windows_style_path(out) }
	for out.len > 1 && !is_windows_drive_root(out) && !is_unc_root(out) {
		if out.ends_with('/') || (strip_backslash && out.ends_with('\\')) {
			out = out[..out.len - 1]
		} else {
			break
		}
	}
	return out
}

// is_path_within_trusted_roots verifies that path canonicalizes inside at least
// one canonicalized root directory on an exact path-segment boundary.
pub fn is_path_within_trusted_roots(path string, trusted_roots []string) bool {
	canon_path := normalize_path_key(canonicalize_path(path) or { return false })
	for root in trusted_roots {
		canon_root := normalize_path_key(canonicalize_path(root) or { continue })
		if canon_root == '/' || is_windows_drive_root(canon_root) || is_unc_root(canon_root) {
			if canon_path.starts_with(canon_root) {
				return true
			}
			continue
		}
		if canon_path == canon_root || canon_path.starts_with(canon_root + '/') {
			return true
		}
	}
	return false
}

pub struct TrustStore {
pub:
	store_path string
pub mut:
	trusted_paths   map[string]bool
	trusted_configs map[string]string
}

pub fn TrustStore.new(store_path string) TrustStore {
	return TrustStore{
		store_path: store_path
	}
}

pub fn TrustStore.load(store_path string) !TrustStore {
	mut store := TrustStore.new(store_path)
	if store_path.len == 0 || !os.exists(store_path) {
		return store
	}
	content := os.read_file(store_path)!
	for raw_line in content.split_into_lines() {
		line := raw_line.trim_space()
		if line.len == 0 || line.starts_with('#') {
			continue
		}
		if line.contains_u8(0) {
			return error('corrupt trust store entry')
		}
		parts := line.split('\t')
		if parts.len == 2 && parts[0] == 'PATH' {
			canon := normalize_path_key(canonicalize_path(parts[1]) or { continue })
			store.trusted_paths[canon] = true
		} else if parts.len == 3 && parts[0] == 'FILE' && parts[1].len == 64 {
			canon := normalize_path_key(canonicalize_path(parts[2]) or { continue })
			store.trusted_configs[canon] = parts[1]
		}
	}
	return store
}

pub fn (store &TrustStore) save() ! {
	if store.store_path.len == 0 {
		return error('trust store path is empty')
	}
	dir := os.dir(store.store_path)
	if dir.len > 0 {
		os.mkdir_all(dir)!
		$if !windows {
			os.chmod(dir, 0o700)!
		}
	}
	mut lines := []string{}
	mut paths := store.trusted_paths.keys()
	paths.sort()
	for p in paths {
		if store.trusted_paths[p] {
			reject_path_control_bytes(p)!
			lines << 'PATH\t${p}'
		}
	}
	mut cfg_paths := store.trusted_configs.keys()
	cfg_paths.sort()
	for p in cfg_paths {
		digest := store.trusted_configs[p]
		if digest.len == 64 {
			reject_path_control_bytes(p)!
			lines << 'FILE\t${digest}\t${p}'
		}
	}
	payload := if lines.len > 0 { lines.join('\n') + '\n' } else { '' }
	os.write_file(store.store_path, payload)!
	$if !windows {
		os.chmod(store.store_path, 0o600)!
	}
}

pub fn (mut store TrustStore) trust_path(path string) ! {
	canon := normalize_path_key(canonicalize_path(path)!)
	store.trusted_paths[canon] = true
}

pub fn (mut store TrustStore) trust_config_file(path string, content []u8) ! {
	canon := normalize_path_key(canonicalize_path(path)!)
	store.trusted_configs[canon] = sha256.sum(content).hex()
}

pub fn (mut store TrustStore) revoke_path(path string) ! {
	canon := normalize_path_key(canonicalize_path(path)!)
	store.trusted_paths.delete(canon)
	store.trusted_configs.delete(canon)
}

pub fn (store &TrustStore) is_path_trusted(path string) bool {
	canon := normalize_path_key(canonicalize_path(path) or { return false })
	if canon in store.trusted_paths && store.trusted_paths[canon] {
		return true
	}
	roots := store.trusted_paths.keys()
	return is_path_within_trusted_roots(canon, roots)
}

pub fn (store &TrustStore) is_config_trusted(path string, content []u8) bool {
	canon := normalize_path_key(canonicalize_path(path) or { return false })
	expected := store.trusted_configs[canon] or { return false }
	return expected == sha256.sum(content).hex()
}

// validate_config_trust evaluates whether a configuration source and its
// execution-sensitive keys may run without an explicit user trust prompt.
pub fn validate_config_trust(input ConfigTrustInput, store &TrustStore, trusted_roots []string) ConfigTrustReport {
	mut issues := []UntrustedConfigIssue{}

	mut source_trusted := false
	if input.source_path.len > 0 {
		if store.is_config_trusted(input.source_path, input.source_content) {
			source_trusted = true
		} else if !input.from_untrusted_workspace {
			source_trusted = is_path_within_trusted_roots(input.source_path, trusted_roots)
				|| store.is_path_trusted(input.source_path)
		}
	} else if !input.from_untrusted_workspace {
		source_trusted = true
	}

	if wd := input.working_directory {
		canon_wd := canonicalize_path(wd) or { '' }
		if canon_wd.len == 0 {
			issues << UntrustedConfigIssue{
				key:    'working-directory'
				value:  wd
				reason: 'working-directory failed path canonicalization'
			}
		} else if !source_trusted || input.from_untrusted_workspace {
			if !is_path_within_trusted_roots(canon_wd, trusted_roots)
				&& !store.is_path_trusted(canon_wd) {
				issues << UntrustedConfigIssue{
					key:    'working-directory'
					value:  canon_wd
					reason: 'working-directory lies outside trusted roots'
				}
			}
		}
	}

	if !source_trusted {
		if cmd := input.command {
			issues << UntrustedConfigIssue{
				key:    'command'
				value:  cmd
				reason: 'untrusted config cannot execute custom command without approval'
			}
		}
		if init_cmd := input.initial_command {
			issues << UntrustedConfigIssue{
				key:    'initial-command'
				value:  init_cmd
				reason: 'untrusted config cannot execute initial-command without approval'
			}
		}
		for shader in input.custom_shaders {
			issues << UntrustedConfigIssue{
				key:    'custom-shader'
				value:  shader
				reason: 'untrusted config cannot load custom shaders without approval'
			}
		}
		if si := input.shell_integration_override {
			issues << UntrustedConfigIssue{
				key:    'shell-integration'
				value:  si
				reason: 'untrusted config cannot override shell-integration without approval'
			}
		}
		if sif := input.shell_integration_features_override {
			issues << UntrustedConfigIssue{
				key:    'shell-integration-features'
				value:  sif
				reason: 'untrusted config cannot override shell-integration-features without approval'
			}
		}
		for cfg in input.config_files {
			issues << UntrustedConfigIssue{
				key:    'config-file'
				value:  cfg
				reason: 'untrusted config cannot include external config files without approval'
			}
		}
		for env_key in input.env_keys {
			issues << UntrustedConfigIssue{
				key:    'env'
				value:  env_key
				reason: 'untrusted config cannot override environment variables without approval'
			}
		}
	}

	trusted := issues.len == 0
	return ConfigTrustReport{
		decision: if trusted { .trusted } else { .prompt_required }
		trusted:  trusted
		issues:   issues
	}
}
