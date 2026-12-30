#!/usr/bin/env -S v run

// Render Winget and Scoop manifests for a Witty Windows release.
import flag
import json2
import os

struct ScoopArch {
	url  string
	hash string
}

struct ScoopCheckver {
	github string
}

struct ScoopManifest {
	version      string
	extract_dir  string
	bin          string
	architecture map[string]ScoopArch
}

fn is_valid_sha256(s string) bool {
	if s.len != 64 {
		return false
	}
	for ch in s {
		is_hex := (ch >= `0` && ch <= `9`) || (ch >= `A` && ch <= `F`) || (ch >= `a` && ch <= `f`)
		if !is_hex {
			return false
		}
	}
	return true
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
			if all_token {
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

fn main() {
	mut fp := flag.new_flag_parser(os.args)
	fp.application('generate_manifests.vsh')
	fp.description('Generate Winget and Scoop manifests for a Witty Windows release.')
	version := fp.string('version', 0, '', 'SemVer version without leading v.')
	tag := fp.string('tag', 0, '', 'Git release tag (for example 0.0.13).')
	sha_x64_raw := fp.string('sha256-x86-64', 0, '', 'SHA-256 hex digest for x86_64 zip.')
	sha_arm64_raw := fp.string('sha256-aarch64', 0, '', 'SHA-256 hex digest for aarch64 zip.')
	templates_dir := fp.string('templates-dir', 0, os.dir(os.real_path(@FILE)),
		'Directory containing winget/ and scoop/ templates.')
	out_dir := fp.string('out-dir', 0, '', 'Output directory for rendered manifests.')
	fp.finalize() or {
		eprintln(err)
		exit(1)
	}

	if version.trim_space() == '' || tag.trim_space() == '' || out_dir.trim_space() == '' {
		eprintln('Required flags: --version, --tag, --sha256-x86-64, --sha256-aarch64, --out-dir')
		exit(1)
	}
	sha_x64 := sha_x64_raw.trim_space().to_upper()
	sha_arm64 := sha_arm64_raw.trim_space().to_upper()
	if !is_valid_sha256(sha_x64) {
		eprintln('Invalid SHA-256 digest for x86_64: ${sha_x64}')
		exit(1)
	}
	if !is_valid_sha256(sha_arm64) {
		eprintln('Invalid SHA-256 digest for aarch64: ${sha_arm64}')
		exit(1)
	}

	tokens := {
		'__VERSION__':        version.trim_space()
		'__TAG__':            tag.trim_space()
		'__SHA256_X86_64__':  sha_x64
		'__SHA256_AARCH64__': sha_arm64
	}

	winget_src := os.join_path(templates_dir, 'winget')
	winget_out := os.join_path(out_dir, 'winget')
	winget_expected := {
		'witty-terminal.witty.yaml':              '# yaml-language-server: \$schema=https://aka.ms/winget-manifest.version.1.28.0.schema.json'
		'witty-terminal.witty.installer.yaml':    '# yaml-language-server: \$schema=https://aka.ms/winget-manifest.installer.1.28.0.schema.json'
		'witty-terminal.witty.locale.en-US.yaml': '# yaml-language-server: \$schema=https://aka.ms/winget-manifest.defaultLocale.1.28.0.schema.json'
	}
	for name, expected_header in winget_expected {
		dst := os.join_path(winget_out, name)
		render_template(os.join_path(winget_src, '${name}.in'), dst, tokens) or {
			eprintln(err)
			exit(1)
		}
		rendered := os.read_file(dst) or {
			eprintln(err)
			exit(1)
		}
		if !rendered.starts_with('${expected_header}\n') {
			eprintln('Rendered Winget manifest missing expected schema header: ${name}')
			exit(1)
		}
		if !rendered.contains('ManifestVersion: 1.28.0') {
			eprintln('Rendered Winget manifest missing ManifestVersion 1.28.0: ${name}')
			exit(1)
		}
		if name == 'witty-terminal.witty.installer.yaml'
			&& !rendered.contains('RelativeFilePath: witty\\bin\\witty.exe') {
			eprintln('Rendered Winget installer manifest has unexpected RelativeFilePath')
			exit(1)
		}
	}

	scoop_out := os.join_path(out_dir, 'scoop', 'witty.json')
	render_template(os.join_path(templates_dir, 'scoop', 'witty.json.in'), scoop_out, tokens) or {
		eprintln(err)
		exit(1)
	}
	scoop_raw := os.read_file(scoop_out) or {
		eprintln(err)
		exit(1)
	}
	parsed := json2.decode[ScoopManifest](scoop_raw) or {
		eprintln('Rendered Scoop JSON invalid: ${err}')
		exit(1)
	}
	if parsed.version != tokens['__VERSION__'] {
		eprintln('Rendered Scoop version mismatch')
		exit(1)
	}
	if parsed.extract_dir != 'witty' {
		eprintln('Rendered Scoop extract_dir mismatch: ${parsed.extract_dir}')
		exit(1)
	}
	if parsed.bin != 'bin\\witty.exe' {
		eprintln('Rendered Scoop bin mismatch: ${parsed.bin}')
		exit(1)
	}
	if parsed.architecture['64bit'].hash != sha_x64 {
		eprintln('Rendered Scoop x86_64 hash mismatch')
		exit(1)
	}
	if parsed.architecture['arm64'].hash != sha_arm64 {
		eprintln('Rendered Scoop arm64 hash mismatch')
		exit(1)
	}

	println('Generated Winget and Scoop manifests in ${out_dir}')
}
