module cli

import cli_args
import os
import terminfo

const ssh_forwarded_env_vars = ['COLORTERM', 'TERM_PROGRAM', 'TERM_PROGRAM_VERSION']

// OpenSSH option letters that consume a separate argument when no value is
// attached to the same token (e.g. `-p 2222` vs `-p2222`).
const ssh_value_flags = [u8(`B`), `b`, `c`, `D`, `E`, `e`, `F`, `I`, `i`, `J`, `L`, `l`, `m`, `O`,
	`o`, `p`, `P`, `Q`, `R`, `S`, `W`, `w`]

// Flags that interfere with a non-interactive stdin `tic -x -` pre-flight call.
const ssh_preflight_skip_flags = [u8(`t`), `N`, `f`, `n`, `M`, `G`, `V`]
const ssh_preflight_skip_value_flags = [u8(`D`), `L`, `R`, `W`]

pub struct SshOptions {
pub mut:
	forward_env bool   = true
	terminfo    bool   = true
	cache       bool   = true
	ssh         string = 'ssh'
	verbose     bool
}

pub fn (opts SshOptions) deinit() {
	_ = opts
}

pub fn (opts SshOptions) help() ! {
	_ = opts
	action_options_help()!
}

pub struct SshParsedArgs {
pub:
	options  SshOptions
	ssh_args []string
}

pub struct SshInvocation {
pub:
	executable       string
	args             []string
	destination      string
	cache_key        string
	install_terminfo bool
	install_args     []string
}

// parse_ssh_args parses Witty-owned flags for `witty +ssh [flags] [--] <ssh args...>`.
// Parsing stops at `--` or at the first argument that is not a Witty `+ssh` flag,
// passing all remaining arguments verbatim to `ssh`.
pub fn parse_ssh_args(args []string) !SshParsedArgs {
	mut opts := SshOptions{}
	mut ssh_args := []string{}
	mut i := 0
	for i < args.len {
		arg := args[i]
		if arg == '+ssh' {
			i++
			continue
		}
		if arg == '--' {
			ssh_args = args[i + 1..].clone()
			break
		}
		if arg in ['-h', '--help'] {
			action_options_help()!
		}
		if arg == '--forward-env' {
			opts.forward_env = true
			i++
			continue
		}
		if arg.starts_with('--forward-env=') {
			opts.forward_env = cli_args.parse_bool(arg['--forward-env='.len..]) or {
				return error('invalid value')
			}
			i++
			continue
		}
		if arg == '--terminfo' {
			opts.terminfo = true
			i++
			continue
		}
		if arg.starts_with('--terminfo=') {
			opts.terminfo = cli_args.parse_bool(arg['--terminfo='.len..]) or {
				return error('invalid value')
			}
			i++
			continue
		}
		if arg == '--cache' {
			opts.cache = true
			i++
			continue
		}
		if arg.starts_with('--cache=') {
			opts.cache = cli_args.parse_bool(arg['--cache='.len..]) or {
				return error('invalid value')
			}
			i++
			continue
		}
		if arg == '--verbose' {
			opts.verbose = true
			i++
			continue
		}
		if arg.starts_with('--verbose=') {
			opts.verbose = cli_args.parse_bool(arg['--verbose='.len..]) or {
				return error('invalid value')
			}
			i++
			continue
		}
		if arg == '--ssh' {
			return error('value required')
		}
		if arg.starts_with('--ssh=') {
			path := arg['--ssh='.len..]
			if path.len == 0 {
				return error('The --ssh flag requires a non-empty executable path.')
			}
			opts.ssh = path
			i++
			continue
		}
		if arg.starts_with('--') {
			return error('invalid field')
		}
		ssh_args = args[i..].clone()
		break
	}
	return SshParsedArgs{
		options:  opts
		ssh_args: ssh_args
	}
}

// extract_ssh_target scans OpenSSH command-line arguments and returns the raw
// destination token plus a validated cache key (or empty string if invalid).
pub fn extract_ssh_target(ssh_args []string) (string, string) {
	mut login_user := ''
	mut destination := ''
	mut end_of_opts := false
	mut i := 0
	for i < ssh_args.len {
		arg := ssh_args[i]
		if !end_of_opts {
			if arg == '--' {
				end_of_opts = true
				i++
				continue
			}
			if arg.len > 1 && arg[0] == `-` {
				mut consumed_next := false
				for j := 1; j < arg.len; j++ {
					ch := arg[j]
					if ch in ssh_value_flags {
						attached := arg[j + 1..]
						if attached.len > 0 {
							if ch == `l` {
								login_user = attached
							}
						} else if i + 1 < ssh_args.len {
							i++
							if ch == `l` {
								login_user = ssh_args[i]
							}
						}
						consumed_next = true
						break
					}
				}
				_ = consumed_next
				i++
				continue
			}
		}
		destination = arg
		break
	}
	if destination.len == 0 {
		return '', ''
	}
	cache_key := normalize_ssh_cache_key(destination, login_user)
	if !valid_ssh_cache_key(cache_key) {
		return destination, ''
	}
	return destination, cache_key
}

fn normalize_ssh_cache_key(destination string, login_user string) string {
	mut target := destination
	if target.starts_with('ssh://') {
		target = target['ssh://'.len..]
		slash := target.index_u8(`/`)
		if slash >= 0 {
			target = target[..slash]
		}
		mut user_prefix := ''
		at := target.index_u8(`@`)
		if at >= 0 {
			user_prefix = target[..at]
			target = target[at + 1..]
		} else if login_user.len > 0 {
			user_prefix = login_user
		}
		if target.starts_with('[') {
			close := target.index_u8(`]`)
			if close >= 0 {
				target = target[1..close]
			}
		} else {
			colon := target.last_index_u8(`:`)
			if colon >= 0 && target.index_u8(`:`) == colon {
				target = target[..colon]
			}
		}
		if user_prefix.len > 0 {
			return '${user_prefix}@${target}'
		}
		return target
	}
	if !target.contains('@') && login_user.len > 0 {
		return '${login_user}@${target}'
	}
	return target
}

fn quote_ssh_setenv_value(value string) string {
	mut needs_quote := false
	for b in value.bytes() {
		if b in [` `, `\t`, `"`, `'`, `\\`] {
			needs_quote = true
			break
		}
	}
	if !needs_quote {
		return value
	}
	mut escaped := value.replace('\\', '\\\\')
	escaped = escaped.replace('"', '\\"')
	return '"${escaped}"'
}

// format_setenv_value builds an OpenSSH `SetEnv` option value for the given
// environment map and key list, skipping unset/empty values and values with
// control newlines or NUL bytes.
pub fn format_setenv_value(env map[string]string, keys []string) ?string {
	mut pairs := []string{}
	for key in keys {
		value := env[key] or { continue }
		if value.len == 0 || value.contains('\0') || value.contains('\r') || value.contains('\n') {
			continue
		}
		pairs << '${key}=${quote_ssh_setenv_value(value)}'
	}
	if pairs.len == 0 {
		return none
	}
	return pairs.join(' ')
}

fn ssh_args_has_setenv(ssh_args []string) bool {
	mut i := 0
	for i < ssh_args.len {
		arg := ssh_args[i]
		if arg == '--' {
			break
		}
		if arg == '-o' && i + 1 < ssh_args.len {
			opt := ssh_args[i + 1].trim_space().to_lower()
			if opt.starts_with('setenv=') || opt.starts_with('setenv ') {
				return true
			}
			i += 2
			continue
		}
		if arg.starts_with('-o') && arg.len > 2 {
			opt := arg[2..].trim_space().to_lower()
			if opt.starts_with('setenv=') || opt.starts_with('setenv ') {
				return true
			}
		}
		if arg.len > 1 && arg[0] == `-` {
			mut skip_next := false
			for j := 1; j < arg.len; j++ {
				if arg[j] in ssh_value_flags {
					if j + 1 == arg.len {
						skip_next = true
					}
					break
				}
			}
			i += if skip_next { 2 } else { 1 }
			continue
		}
		break
	}
	return false
}

// build_terminfo_install_args constructs the non-interactive SSH invocation
// used to compile Witty's terminfo entry on the remote host via `tic -x -`.
pub fn build_terminfo_install_args(ssh_args []string, destination string) []string {
	mut out := []string{}
	mut i := 0
	for i < ssh_args.len {
		arg := ssh_args[i]
		if arg == '--' {
			break
		}
		if arg.len > 1 && arg[0] == `-` {
			mut kept := []u8{}
			mut extra_arg := ?string(none)
			mut drop_flag := false
			for j := 1; j < arg.len; j++ {
				ch := arg[j]
				if ch in ssh_value_flags {
					attached := arg[j + 1..]
					if ch in ssh_preflight_skip_value_flags {
						drop_flag = true
						if attached.len == 0 && i + 1 < ssh_args.len {
							i++
						}
					} else {
						kept << ch
						if attached.len > 0 {
							kept << attached.bytes()
						} else if i + 1 < ssh_args.len {
							i++
							extra_arg = ssh_args[i]
						}
					}
					break
				}
				if ch in ssh_preflight_skip_flags {
					continue
				}
				kept << ch
			}
			if kept.len > 0 {
				out << '-' + kept.bytestr()
				if val := extra_arg {
					out << val
				}
			} else if !drop_flag {
				// All flags in this cluster were skipped.
			}
			i++
			continue
		}
		break
	}
	out << '-T'
	out << '--'
	out << destination
	out << 'tic -x -'
	return out
}

// build_ssh_invocation computes the complete SSH wrapper execution plan
// without performing I/O so argument parsing, env forwarding, and cache
// decisions are deterministically testable.
pub fn build_ssh_invocation(parsed SshParsedArgs, env map[string]string, cache_hit bool) SshInvocation {
	destination, cache_key := extract_ssh_target(parsed.ssh_args)
	mut final_args := []string{}
	if parsed.options.forward_env && !ssh_args_has_setenv(parsed.ssh_args) {
		if setenv := format_setenv_value(env, ssh_forwarded_env_vars) {
			final_args << '-o'
			final_args << 'SetEnv=${setenv}'
		}
	}
	final_args << parsed.ssh_args
	install_terminfo := parsed.options.terminfo && destination.len > 0
		&& !(parsed.options.cache && cache_hit)
	install_args := if install_terminfo {
		build_terminfo_install_args(parsed.ssh_args, destination)
	} else {
		[]string{}
	}
	return SshInvocation{
		executable:       parsed.options.ssh
		args:             final_args
		destination:      destination
		cache_key:        cache_key
		install_terminfo: install_terminfo
		install_args:     install_args
	}
}

fn collect_ssh_forwarded_env() map[string]string {
	mut env := map[string]string{}
	for key in ssh_forwarded_env_vars {
		if value := os.getenv_opt(key) {
			if value.len > 0 {
				env[key] = value
			}
		}
	}
	return env
}

fn install_remote_terminfo(executable string, install_args []string, terminfo_src string, verbose bool) ! {
	mut proc := os.new_process(executable)
	proc.set_args(install_args)
	proc.set_redirect_stdio()
	proc.run()
	proc.stdin_write(terminfo_src)
	$if !windows {
		if proc.stdio_fd[0] != -1 {
			os.fd_close(proc.stdio_fd[0])
			proc.stdio_fd[0] = -1
		}
	}
	err_output := proc.stderr_slurp()
	_ = proc.stdout_slurp()
	proc.wait()
	code := proc.code
	proc.close()
	if code != 0 {
		if verbose && err_output.len > 0 {
			return error('remote tic exited with status ${code}: ${err_output.trim_space()}')
		}
		return error('remote tic exited with status ${code}')
	}
}

pub fn run_ssh(args []string) !int {
	return run_ssh_with_env(args, collect_ssh_forwarded_env(), none)
}

fn run_ssh_with_env(args []string, env map[string]string, custom_cache ?SshDiskCache) !int {
	parsed := parse_ssh_args(args) or {
		if is_action_help_requested(err) {
			return err
		}
		return err
	}
	if parsed.ssh_args.len == 0 {
		eprintln('Usage: witty +ssh [flags] [--] <ssh args...>')
		return 1
	}

	_, cache_key := extract_ssh_target(parsed.ssh_args)
	mut cache := ?SshDiskCache(custom_cache)
	if cache == none && parsed.options.cache {
		if path := SshDiskCache.default_path('witty') {
			cache = SshDiskCache{
				path: path
			}
		}
	}

	mut cache_hit := false
	if parsed.options.terminfo && parsed.options.cache && cache_key.len > 0 {
		if c := cache {
			cache_hit = c.contains(cache_key) or {
				if parsed.options.verbose {
					eprintln('witty +ssh: failed to read ssh cache: ${err}')
				}
				false
			}
		}
	}

	inv := build_ssh_invocation(parsed, env, cache_hit)
	if parsed.options.verbose {
		eprintln('witty +ssh: target=${inv.destination} cache_key=${inv.cache_key} cache_hit=${cache_hit} install_terminfo=${inv.install_terminfo}')
	}

	if inv.install_terminfo {
		if parsed.options.verbose {
			eprintln('witty +ssh: installing xterm-witty terminfo on ${inv.destination}')
		}
		if _ := install_remote_terminfo(inv.executable, inv.install_args, terminfo.witty.encode(),
			parsed.options.verbose)
		{
			if parsed.options.cache && inv.cache_key.len > 0 {
				if c := cache {
					c.add(inv.cache_key) or {
						if parsed.options.verbose {
							eprintln('witty +ssh: failed to update ssh cache: ${err}')
						}
					}
				}
			}
		} else {
			eprintln('witty +ssh: warning: failed to install xterm-witty terminfo: ${err}')
		}
	} else if parsed.options.verbose && parsed.options.terminfo && cache_hit {
		eprintln('witty +ssh: terminfo already cached for ${inv.cache_key}')
	}

	$if windows {
		mut proc := os.new_process(inv.executable)
		proc.set_args(inv.args)
		proc.run()
		proc.wait()
		code := proc.code
		proc.close()
		return code
	} $else {
		os.execvp(inv.executable, inv.args) or {
			eprintln('witty +ssh: failed to execute ${inv.executable}: ${err.msg()}')
			return 1
		}
		return 0
	}
}
