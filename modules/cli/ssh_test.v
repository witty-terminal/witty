module cli

import os

fn test_parse_ssh_args_defaults_and_flags() {
	parsed := parse_ssh_args(['+ssh', 'user@example.com'])!
	assert parsed.options.forward_env
	assert parsed.options.terminfo
	assert parsed.options.cache
	assert parsed.options.ssh == 'ssh'
	assert !parsed.options.verbose
	assert parsed.ssh_args == ['user@example.com']

	custom := parse_ssh_args([
		'+ssh',
		'--forward-env=false',
		'--terminfo=false',
		'--cache=false',
		'--ssh=/usr/bin/ssh',
		'--verbose',
		'--',
		'-p',
		'2222',
		'example.com',
		'--help',
	])!
	assert !custom.options.forward_env
	assert !custom.options.terminfo
	assert !custom.options.cache
	assert custom.options.ssh == '/usr/bin/ssh'
	assert custom.options.verbose
	assert custom.ssh_args == ['-p', '2222', 'example.com', '--help']
}

fn test_parse_ssh_args_stops_at_ssh_flags_and_handles_help() {
	parsed := parse_ssh_args(['+ssh', '--verbose=true', '-p', '2222', 'host', '--help'])!
	assert parsed.options.verbose
	assert parsed.ssh_args == ['-p', '2222', 'host', '--help']

	if _ := parse_ssh_args(['+ssh', '--help']) {
		assert false, 'expected ActionHelpRequested'
	} else {
		assert is_action_help_requested(err)
	}
	if _ := parse_ssh_args(['+ssh', '-h']) {
		assert false, 'expected ActionHelpRequested'
	} else {
		assert is_action_help_requested(err)
	}
	if _ := parse_ssh_args(['+ssh', '--ssh=']) {
		assert false, 'empty --ssh= must fail'
	} else {
		assert err.msg().contains('non-empty')
	}
	if _ := parse_ssh_args(['+ssh', '--ssh', '/usr/bin/ssh']) {
		assert false, '--ssh without = must fail'
	} else {
		assert err.msg() == 'value required'
	}
	if _ := parse_ssh_args(['+ssh', '--unknown']) {
		assert false, 'unknown witty flag must fail'
	} else {
		assert err.msg() == 'invalid field'
	}
	if _ := parse_ssh_args(['+ssh', '--cache=maybe']) {
		assert false, 'invalid bool must fail'
	} else {
		assert err.msg() == 'invalid value'
	}
}

fn test_extract_ssh_target_handles_options_user_and_urls() {
	dest, key := extract_ssh_target(['-p', '2222', '-i', '/key', 'alice@example.com', 'ls'])
	assert dest == 'alice@example.com'
	assert key == 'alice@example.com'

	dest2, key2 := extract_ssh_target(['-l', 'bob', '-4t', 'example.org'])
	assert dest2 == 'example.org'
	assert key2 == 'bob@example.org'

	dest3, key3 := extract_ssh_target(['-lcarol', '-p2200', 'server.local'])
	assert dest3 == 'server.local'
	assert key3 == 'carol@server.local'

	dest4, key4 := extract_ssh_target(['ssh://dave@host.example:2222'])
	assert dest4 == 'ssh://dave@host.example:2222'
	assert key4 == 'dave@host.example'

	dest5, key5 := extract_ssh_target(['ssh://[2001:db8::1]:2222'])
	assert dest5 == 'ssh://[2001:db8::1]:2222'
	assert key5 == '2001:db8::1'

	dest6, key6 := extract_ssh_target(['--', '-weird-host'])
	assert dest6 == '-weird-host'
	assert key6 == ''

	dest7, key7 := extract_ssh_target(['-V'])
	assert dest7 == ''
	assert key7 == ''
}

fn test_format_setenv_value_and_quoting() {
	assert format_setenv_value(map[string]string{}, ssh_forwarded_env_vars) == none
	env := {
		'COLORTERM':            'truecolor'
		'TERM_PROGRAM':         'witty'
		'TERM_PROGRAM_VERSION': '1.3.0 dev'
	}
	assert format_setenv_value(env, ssh_forwarded_env_vars)? == 'COLORTERM=truecolor TERM_PROGRAM=witty TERM_PROGRAM_VERSION="1.3.0 dev"'

	unsafe_env := {
		'COLORTERM':    'truecolor\nInjected=1'
		'TERM_PROGRAM': 'witty'
	}
	assert format_setenv_value(unsafe_env, ssh_forwarded_env_vars)? == 'TERM_PROGRAM=witty'
}

fn test_build_ssh_invocation_env_forwarding_and_terminfo_cache() {
	env := {
		'COLORTERM':            'truecolor'
		'TERM_PROGRAM':         'witty'
		'TERM_PROGRAM_VERSION': '1.3.0'
	}
	parsed := parse_ssh_args(['+ssh', '-p', '2222', '-t', '-L', '8080:localhost:80', 'user@example.com',
		'echo hi'])!

	miss := build_ssh_invocation(parsed, env, false)
	assert miss.executable == 'ssh'
	assert miss.destination == 'user@example.com'
	assert miss.cache_key == 'user@example.com'
	assert miss.install_terminfo
	assert miss.install_args == ['-p', '2222', '-T', '--', 'user@example.com', 'tic -x -']
	assert miss.args == [
		'-o',
		'SetEnv=COLORTERM=truecolor TERM_PROGRAM=witty TERM_PROGRAM_VERSION=1.3.0',
		'-p',
		'2222',
		'-t',
		'-L',
		'8080:localhost:80',
		'user@example.com',
		'echo hi',
	]

	hit := build_ssh_invocation(parsed, env, true)
	assert !hit.install_terminfo
	assert hit.install_args.len == 0

	no_cache := parse_ssh_args(['+ssh', '--cache=false', 'user@example.com'])!
	assert build_ssh_invocation(no_cache, env, true).install_terminfo

	no_terminfo := parse_ssh_args(['+ssh', '--terminfo=false', 'user@example.com'])!
	assert !build_ssh_invocation(no_terminfo, env, false).install_terminfo

	explicit_setenv := parse_ssh_args(['+ssh', '-o', 'SetEnv=FOO=bar', 'user@example.com'])!
	explicit_inv := build_ssh_invocation(explicit_setenv, env, false)
	assert explicit_inv.args == ['-o', 'SetEnv=FOO=bar', 'user@example.com']

	no_env := parse_ssh_args(['+ssh', '--forward-env=false', 'user@example.com'])!
	assert build_ssh_invocation(no_env, env, false).args == ['user@example.com']
}

fn test_build_terminfo_install_args_strips_conflicting_flags() {
	args := build_terminfo_install_args(['-4tp2222', '-fN', '-D', '1080', '-o',
		'StrictHostKeyChecking=no'], 'host.example')
	assert args == ['-4p2222', '-o', 'StrictHostKeyChecking=no', '-T', '--', 'host.example',
		'tic -x -']
}

fn test_run_ssh_installs_terminfo_and_updates_cache_with_fake_ssh() {
	$if windows {
		return
	}
	dir := os.join_path(os.temp_dir(), 'witty-ssh-wrapper-${os.getpid()}')
	os.rmdir_all(dir) or {}
	os.mkdir_all(dir)!
	defer {
		os.rmdir_all(dir) or {}
	}
	cache_path := os.join_path(dir, 'ssh_cache')
	cache := SshDiskCache{
		path: cache_path
	}
	log_path := os.join_path(dir, 'ssh.log')
	stdin_path := os.join_path(dir, 'tic.in')
	fake_ssh := os.join_path(dir, 'fake-ssh')
	os.write_file(fake_ssh, '#!/bin/sh\n' + 'echo "ARGS:$*" >> "${log_path}"\n' +
		'case " $* " in\n' + '  *" -T "*) cat > "${stdin_path}" ;;\n' + 'esac\n' + 'exit 0\n')!
	os.chmod(fake_ssh, 0o755)!

	env := {
		'COLORTERM':    'truecolor'
		'TERM_PROGRAM': 'witty'
	}
	// First call: cache miss triggers terminfo install and records host.
	install_args := build_terminfo_install_args(['-p', '2222'], 'alice@host.example')
	install_remote_terminfo(fake_ssh, install_args, 'xterm-witty|witty|Witty,\n\tam,\n', true)!
	assert cache.add('alice@host.example')! == .added
	assert cache.contains('alice@host.example')!
	assert os.read_file(stdin_path)!.starts_with('xterm-witty|witty|Witty,\n')
	assert os.read_file(log_path)!.contains('ARGS:-p 2222 -T -- alice@host.example tic -x -')

	// Second invocation plan: cache hit skips terminfo install.
	parsed := parse_ssh_args(['+ssh', '--ssh=${fake_ssh}', '-p', '2222', 'alice@host.example'])!
	inv := build_ssh_invocation(parsed, env, cache.contains('alice@host.example')!)
	assert !inv.install_terminfo
	assert inv.args[0] == '-o'
	assert inv.args[1] == 'SetEnv=COLORTERM=truecolor TERM_PROGRAM=witty'
}
