#!/usr/bin/env -S v run

// Build per-platform .mcpb bundles and a release server.json for registry.modelcontextprotocol.io.
import crypto.sha256
import flag
import json2
import os

struct McpbTarget {
	name        string
	archive     string
	kind        string
	platform    string
	extract_rel string
	entry_point string
}

struct McpTransport {
	typ string @[json: 'type']
}

struct McpNamedArg {
	typ         string @[json: 'type']
	name        string
	description string
	is_required bool @[json: 'isRequired']
}

struct McpPackage {
	registry_type     string @[json: 'registryType']
	identifier        string
	version           string
	file_sha256       string @[json: 'fileSha256']
	transport         McpTransport
	package_arguments []McpNamedArg @[json: 'packageArguments']
}

fn run_checked(exe string, args []string, cwd string) ! {
	exe_path := os.find_abs_path_of_executable(exe) or {
		return error('Required executable not found in PATH: ${exe}')
	}
	mut proc := os.new_process(exe_path)
	proc.set_args(args)
	if cwd != '' {
		proc.set_work_folder(cwd)
	}
	proc.set_redirect_stdio()
	proc.run()
	proc.wait()
	exit_code := proc.code
	stderr_out := proc.stderr_slurp()
	stdout_out := proc.stdout_slurp()
	proc.close()
	if exit_code != 0 {
		return error('Command failed (exit ${exit_code}): ${exe} ${args.join(' ')}\n${stdout_out}${stderr_out}')
	}
}

fn has_unresolved_token(content string) bool {
	mut idx := content.index('__') or { return false }
	for {
		rest := content[idx + 2..]
		end := rest.index('__') or { return false }
		if end > 0 {
			candidate := rest[..end]
			mut all_token := true
			for ch in candidate {
				ok := (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`) || ch == `_`
				if !ok {
					all_token = false
					break
				}
			}
			// Allow MCPB built-in runtime substitution variable ${__dirname}.
			if all_token && candidate != 'dirname' {
				return true
			}
		}
		next := rest.index('__') or { return false }
		idx += 2 + next
	}
	return false
}

fn render_template(src string, dst string, tokens map[string]string) ! {
	mut content := os.read_file(src)!
	for key, val in tokens {
		content = content.replace(key, val)
	}
	if has_unresolved_token(content) {
		return error('Unresolved template tokens in ${src}')
	}
	os.mkdir_all(os.dir(dst))!
	os.write_file(dst, content)!
}

fn is_valid_lower_sha256(s string) bool {
	if s.len != 64 {
		return false
	}
	for ch in s {
		ok := (ch >= `0` && ch <= `9`) || (ch >= `a` && ch <= `f`)
		if !ok {
			return false
		}
	}
	return true
}

fn build_bundle(target McpbTarget, archive_path string, version string, manifest_tmpl string, icon_path string, out_path string) !string {
	tmp := os.join_path(os.temp_dir(), 'witty-mcpb-${target.name}-${os.getpid()}')
	os.rmdir_all(tmp) or {}
	defer {
		os.rmdir_all(tmp) or {}
	}
	extract_dir := os.join_path(tmp, 'extract')
	stage_dir := os.join_path(tmp, 'stage')
	os.mkdir_all(extract_dir)!
	os.mkdir_all(stage_dir)!

	if target.kind == 'tar.gz' {
		run_checked('tar', ['-xzf', archive_path, '-C', extract_dir, target.extract_rel], '')!
	} else if target.kind == 'zip' {
		run_checked('unzip', ['-qo', archive_path, target.extract_rel, '-d', extract_dir], '')!
	} else {
		return error('Unsupported archive kind: ${target.kind}')
	}

	src_path := os.join_path(extract_dir, target.extract_rel)
	if !os.exists(src_path) {
		return error('Expected path missing inside ${archive_path}: ${target.extract_rel}')
	}

	dst_path := os.join_path(stage_dir, target.entry_point)
	if target.extract_rel.ends_with('.app') {
		// Copy full macOS app bundle so Frameworks, dylibs, and _CodeSignature stay intact.
		app_dst := os.join_path(stage_dir, 'Witty.app')
		run_checked('cp', ['-a', src_path, app_dst], '')!
	} else {
		os.mkdir_all(os.dir(dst_path))!
		os.cp(src_path, dst_path)!
		if target.platform != 'win32' {
			os.chmod(dst_path, 0o755)!
		}
	}

	os.cp(icon_path, os.join_path(stage_dir, 'icon.png'))!
	render_template(manifest_tmpl, os.join_path(stage_dir, 'manifest.json'), {
		'__VERSION__':     version
		'__PLATFORM__':    target.platform
		'__ENTRY_POINT__': target.entry_point
	})!

	// Validate rendered manifest.json syntax before packing.
	manifest_raw := os.read_file(os.join_path(stage_dir, 'manifest.json'))!
	_ = json2.decode[json2.Any](manifest_raw)!

	os.mkdir_all(os.dir(out_path))!
	abs_out := os.real_path(os.dir(out_path)) + os.path_separator + os.file_name(out_path)
	os.rm(abs_out) or {}

	// -y preserves symlinks (required for macOS Sparkle.framework inside Witty.app).
	run_checked('zip', ['-ryq', abs_out, '.'], stage_dir)!

	bundle_bytes := os.read_bytes(abs_out)!
	if bundle_bytes.len == 0 {
		return error('Generated MCPB bundle is empty: ${abs_out}')
	}
	digest := sha256.hexhash(bundle_bytes.bytestr()).to_lower()
	if !is_valid_lower_sha256(digest) {
		return error('Invalid SHA-256 digest generated for ${abs_out}: ${digest}')
	}
	return digest
}

fn main() {
	script_dir := os.dir(os.real_path(@FILE))
	default_icon := os.join_path(os.dir(script_dir), 'linux', '48.png')

	mut fp := flag.new_flag_parser(os.args)
	fp.application('generate_mcp_bundles.vsh')
	fp.description('Build per-platform .mcpb bundles and release server.json for Witty MCP.')
	version_raw := fp.string('version', 0, '', 'SemVer version without leading v (e.g. 0.0.16).')
	tag_raw := fp.string('tag', 0, '', 'Git release tag (e.g. 0.0.16).')
	dist_dir := fp.string('dist-dir', 0, '', 'Directory containing release archives.')
	out_dir := fp.string('out-dir', 0, '', 'Output directory for .mcpb bundles and server.json.')
	repo_raw := fp.string('repo', 0, 'witty-terminal/witty', 'GitHub owner/repo slug.')
	repo_id_raw := fp.string('repo-id', 0, '1152467177', 'GitHub repository numeric ID.')
	templates_dir := fp.string('templates-dir', 0, script_dir, 'Directory with manifest.json.in and server.json.in.')
	icon_path := fp.string('icon', 0, default_icon, 'Path to 48x48 PNG bundle icon.')
	fp.finalize() or {
		eprintln(err)
		exit(1)
	}

	version := version_raw.trim_space()
	tag := tag_raw.trim_space()
	repo := repo_raw.trim_space()
	repo_id := repo_id_raw.trim_space()
	if version == '' || tag == '' || dist_dir.trim_space() == '' || out_dir.trim_space() == '' {
		eprintln('Required flags: --version, --tag, --dist-dir, --out-dir')
		exit(1)
	}

	manifest_tmpl := os.join_path(templates_dir, 'manifest.json.in')
	server_tmpl := os.join_path(templates_dir, 'server.json.in')
	if !os.is_file(manifest_tmpl) || !os.is_file(server_tmpl) || !os.is_file(icon_path) {
		eprintln('Missing required template or icon in ${templates_dir} / ${icon_path}')
		exit(1)
	}

	targets := [
		McpbTarget{
			name:        'linux-x86_64'
			archive:     'witty-linux-x86_64.tar.gz'
			kind:        'tar.gz'
			platform:    'linux'
			extract_rel: 'witty/bin/witty'
			entry_point: 'bin/witty'
		},
		McpbTarget{
			name:        'linux-aarch64'
			archive:     'witty-linux-aarch64.tar.gz'
			kind:        'tar.gz'
			platform:    'linux'
			extract_rel: 'witty/bin/witty'
			entry_point: 'bin/witty'
		},
		McpbTarget{
			name:        'macos-arm64'
			archive:     'witty-macos-arm64.tar.gz'
			kind:        'tar.gz'
			platform:    'darwin'
			extract_rel: 'witty/Witty.app'
			entry_point: 'Witty.app/Contents/MacOS/witty'
		},
		McpbTarget{
			name:        'windows-x86_64'
			archive:     'witty-windows-x86_64.zip'
			kind:        'zip'
			platform:    'win32'
			extract_rel: 'witty/bin/witty.exe'
			entry_point: 'bin/witty.exe'
		},
		McpbTarget{
			name:        'windows-aarch64'
			archive:     'witty-windows-aarch64.zip'
			kind:        'zip'
			platform:    'win32'
			extract_rel: 'witty/bin/witty.exe'
			entry_point: 'bin/witty.exe'
		},
	]

	mut packages := []McpPackage{}
	for target in targets {
		archive_path := os.join_path(dist_dir, target.archive)
		if !os.is_file(archive_path) {
			eprintln('Skipping ${target.name}: ${archive_path} not present')
			continue
		}
		bundle_name := 'witty-mcp-${target.name}.mcpb'
		bundle_path := os.join_path(out_dir, bundle_name)
		digest := build_bundle(target, archive_path, version, manifest_tmpl, icon_path,
			bundle_path) or {
			eprintln('Failed building ${bundle_name}: ${err}')
			exit(1)
		}
		println('Built ${bundle_name} sha256=${digest}')
		packages << McpPackage{
			registry_type:     'mcpb'
			identifier:        'https://github.com/${repo}/releases/download/${tag}/${bundle_name}'
			version:           version
			file_sha256:       digest
			transport:         McpTransport{
				typ: 'stdio'
			}
			package_arguments: [
				McpNamedArg{
					typ:         'named'
					name:        '--session'
					description: 'Optional default local headless session id'
					is_required: false
				},
				McpNamedArg{
					typ:         'named'
					name:        '--allow-input'
					description: 'Enable session_send tool for writing to the session PTY (disabled by default)'
					is_required: false
				},
			]
		}
	}

	if packages.len == 0 {
		eprintln('No platform release archives found in ${dist_dir}')
		exit(1)
	}

	packages_json := json2.encode(packages, prettify: true)
	server_out := os.join_path(out_dir, 'server.json')
	render_template(server_tmpl, server_out, {
		'__VERSION__':       version
		'__REPO__':          repo
		'__REPO_ID__':       repo_id
		'__PACKAGES_JSON__': packages_json
	}) or {
		eprintln('Failed rendering server.json: ${err}')
		exit(1)
	}

	// Re-parse rendered server.json to confirm valid JSON output.
	server_raw := os.read_file(server_out) or {
		eprintln(err)
		exit(1)
	}
	_ = json2.decode[json2.Any](server_raw) or {
		eprintln('Rendered server.json is invalid JSON: ${err}')
		exit(1)
	}
	println('Generated ${server_out} with ${packages.len} mcpb package(s)')
}
