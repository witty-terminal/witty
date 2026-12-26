#!/usr/bin/env -S v run

// Release jobs only. Sign nested Sparkle code before sealing the outer bundle.
import crypto.rand as crypto_rand
import encoding.base64
import encoding.hex
import flag
import regex
import time

$if !windows {
	#include <sys/stat.h>

	fn C.umask(mask u32) u32
}

@[noreturn]
fn fail(msg string) {
	eprintln('sign_macos.vsh: ${msg}')
	exit(1)
}

fn require_env(name string, missing_msg string) string {
	val := getenv_opt(name) or { '' }
	if val == '' {
		fail(missing_msg)
	}
	return val
}

fn resolve_exe(name string) !string {
	if is_abs_path(name) || name.contains('/') || name.contains(path_separator) {
		if is_file(name) {
			return real_path(name)
		}
		return error('executable not found: ${name}')
	}
	return find_abs_path_of_executable(name) or { error('executable not found in PATH: ${name}') }
}

fn run_foreground(argv []string) ! {
	if argv.len == 0 {
		return error('empty command')
	}
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	p.run()
	p.wait()
	code := p.code
	p.close()
	if code != 0 {
		return error('${argv[0]} exited with code ${code}')
	}
}

fn run_capture(argv []string) !string {
	if argv.len == 0 {
		return error('empty command')
	}
	exe := resolve_exe(argv[0])!
	mut p := new_process(exe)
	p.set_args(argv[1..])
	p.set_redirect_stdio()
	p.run()
	err_reader := spawn p.stderr_slurp()
	out_text := p.stdout_slurp()
	err_text := err_reader.wait()
	p.wait()
	code := p.code
	p.close()
	if code != 0 {
		mut detail := out_text
		if err_text.len > 0 {
			if detail.len > 0 && !detail.ends_with('\n') {
				detail += '\n'
			}
			detail += err_text
		}
		return error('${argv[0]} failed (${code}): ${detail.trim_space()}')
	}
	return out_text
}

fn codesign_item(keychain string, identity string, extra []string) ! {
	mut argv := [
		'codesign',
		'--force',
		'--options',
		'runtime',
		'--timestamp',
		'--keychain',
		keychain,
		'--sign',
		identity,
	]
	argv << extra
	run_foreground(argv)!
}

fn decode_secret_b64(raw string, label string) []u8 {
	cleaned := raw.replace('\r', '').replace('\n', '').trim_space()
	return base64.decode_strict(cleaned) or { fail('invalid base64 in ${label}: ${err}') }
}

fn main() {
	mut fp := flag.new_flag_parser(args)
	fp.application('sign_macos.vsh')
	fp.description('Sign, notarize, staple, and assess the macOS release Witty.app bundle.')
	fp.skip_executable()
	fp.limit_free_args(0, 0) or {
		eprintln(fp.usage())
		fail(err.msg())
	}
	fp.finalize() or {
		eprintln(fp.usage())
		fail(err.msg())
	}

	cert_b64 := require_env('MACOS_CERTIFICATE_BASE64', 'Missing Developer ID Application PKCS12')
	cert_password := require_env('MACOS_CERTIFICATE_PASSWORD', 'Missing PKCS12 password')
	api_key_b64 := require_env('APPLE_API_KEY_BASE64', 'Missing App Store Connect private key')
	api_key_id := require_env('APPLE_API_KEY_ID', 'Missing key ID')
	api_issuer_id := require_env('APPLE_API_ISSUER_ID', 'Missing issuer ID')
	runner_temp := require_env('RUNNER_TEMP', 'Missing RUNNER_TEMP')

	$if !windows {
		C.umask(0o077)
	}

	app := join_path(runner_temp, 'witty', 'Witty.app')
	work := join_path(runner_temp, 'sign.${getpid()}.${time.now().unix_nano()}')
	keychain := join_path(work, 'signing.keychain-db')
	mkdir_all(work) or { fail('failed to create work directory: ${err}') }
	chmod(work, 0o700) or {}
	defer {
		run_capture(['security', 'delete-keychain', keychain]) or {}
		rmdir_all(work) or {}
	}

	rand_bytes := crypto_rand.bytes(32) or { fail('failed to generate keychain password: ${err}') }
	password := hex.encode(rand_bytes)

	cert_path := join_path(work, 'cert.p12')
	key_path := join_path(work, 'key.p8')
	cert_bytes := decode_secret_b64(cert_b64, 'MACOS_CERTIFICATE_BASE64')
	key_bytes := decode_secret_b64(api_key_b64, 'APPLE_API_KEY_BASE64')
	write_file_array(cert_path, cert_bytes) or { fail('failed to write cert.p12: ${err}') }
	write_file_array(key_path, key_bytes) or { fail('failed to write key.p8: ${err}') }
	chmod(cert_path, 0o600) or {}
	chmod(key_path, 0o600) or {}

	run_foreground(['security', 'create-keychain', '-p', password, keychain]) or { fail(err.msg()) }
	run_foreground(['security', 'unlock-keychain', '-p', password, keychain]) or { fail(err.msg()) }
	run_foreground([
		'security',
		'import',
		cert_path,
		'-P',
		cert_password,
		'-k',
		keychain,
		'-T',
		'/usr/bin/codesign',
	]) or { fail(err.msg()) }
	run_capture([
		'security',
		'set-key-partition-list',
		'-S',
		'apple-tool:,apple:,codesign:',
		'-s',
		'-k',
		password,
		keychain,
	]) or { fail(err.msg()) }

	identities_out := run_capture(['security', 'find-identity', '-v', '-p', 'codesigning', keychain]) or {
		fail(err.msg())
	}
	mut identities := []string{}
	for line in identities_out.split_into_lines() {
		if line.contains('"Developer ID Application:') {
			fields := line.fields()
			if fields.len >= 2 {
				identities << fields[1]
			}
		}
	}
	re := regex.regex_opt(r'^[A-F0-9]{40}$') or { fail('invalid regex: ${err}') }
	if identities.len != 1 || !re.matches_string(identities[0]) {
		eprintln('Expected one valid Developer ID Application identity')
		exit(1)
	}
	identity := identities[0]

	framework := join_path(app, 'Contents', 'Frameworks', 'Sparkle.framework')
	version := join_path(framework, 'Versions', 'Current')
	mut xpc_helpers := glob(join_path(version, 'XPCServices', '*.xpc')) or {
		fail('failed to find Sparkle XPCServices: ${err}')
	}
	xpc_helpers.sort()
	if xpc_helpers.len == 0 {
		fail('no Sparkle XPC services found under ${join_path(version, 'XPCServices')}')
	}
	mut helpers := xpc_helpers.clone()
	helpers << join_path(version, 'Autoupdate')
	helpers << join_path(version, 'Updater.app')
	for helper in helpers {
		codesign_item(keychain, identity, ['--preserve-metadata=entitlements', helper]) or {
			fail(err.msg())
		}
	}
	codesign_item(keychain, identity, [framework]) or { fail(err.msg()) }
	codesign_item(keychain, identity, [
		'--entitlements',
		'build_assets/macos/WittyReleaseLocal.entitlements',
		app,
	]) or { fail(err.msg()) }

	run_foreground(['codesign', '--verify', '--deep', '--strict', app]) or { fail(err.msg()) }
	archive := join_path(work, 'Witty.zip')
	run_foreground(['ditto', '-c', '-k', '--keepParent', app, archive]) or { fail(err.msg()) }
	run_foreground([
		'xcrun',
		'notarytool',
		'submit',
		archive,
		'--key',
		key_path,
		'--key-id',
		api_key_id,
		'--issuer',
		api_issuer_id,
		'--wait',
		'--timeout',
		'30m',
	]) or { fail(err.msg()) }
	run_foreground(['xcrun', 'stapler', 'staple', app]) or { fail(err.msg()) }
	run_foreground(['xcrun', 'stapler', 'validate', app]) or { fail(err.msg()) }
	run_foreground(['codesign', '--verify', '--deep', '--strict', app]) or { fail(err.msg()) }
	run_foreground(['spctl', '--assess', '--type', 'execute', '--verbose', app]) or {
		fail(err.msg())
	}
}
