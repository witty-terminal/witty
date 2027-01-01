module build_support

import os

// src/build/GitVersion.zig. Detection belongs to the build process; resulting
// values are passed to the compilation as generated build options.
pub struct GitVersion {
pub:
	short_hash string
	changes    bool
	tag        ?string
	branch     string
}

fn git_run(root string, args []string) !os.Result {
	// Spawn the resolved path: Windows process creation does not search PATH.
	git := resolve_executable('git') or { return error('GitNotFound') }
	mut command := [git, '-C', root]
	command << args
	mut process := os.new_process(command[0])
	process.set_args(command[1..])
	process.set_redirect_stdio()
	process.run()
	output := process.stdout_slurp()
	process.stderr_slurp()
	process.wait()
	result := os.Result{
		exit_code: process.code
		output:    output
	}
	process.close()
	return result
}

@[heap]
struct GitVersionMemo {
mut:
	root    string
	version GitVersion
	error   string
}

// One build process describes one checkout; each compile reuses the first detection.
const git_version_memo = &GitVersionMemo{}

pub fn detect_git_version(root string) !GitVersion {
	mut memo := unsafe { &GitVersionMemo(git_version_memo) }
	if memo.root != root {
		memo.error = ''
		version := detect_git_version_uncached(root) or {
			memo.error = err.msg()
			GitVersion{}
		}
		if memo.error == '' { memo.version = version }
		memo.root = root
	}
	if memo.error != '' { return error(memo.error) }
	return memo.version
}

fn detect_git_version_uncached(root string) !GitVersion {
	branch_result := git_run(root, ['rev-parse', '--abbrev-ref', 'HEAD'])!
	if branch_result.exit_code != 0 { return error('GitNotRepository') }
	branch := branch_result.output.replace('/', '-').trim_right('\r\n ')
	hash_result := git_run(root, ['log', '--pretty=format:%h', '-n', '1'])!
	if hash_result.exit_code != 0 { return error('ExitCodeFailure') }
	tag_result := git_run(root, ['describe', '--exact-match', '--tags'])!
	tag := if tag_result.exit_code == 0 && tag_result.output.len > 0 {
		?string(tag_result.output.trim_right('\r\n '))
	} else {
		?string(none)
	}
	diff_result := git_run(root, ['diff', '--quiet', '--exit-code'])!
	return GitVersion{
		short_hash: hash_result.output.trim_right('\r\n ')
		changes:    diff_result.exit_code != 0
		tag:        tag
		branch:     branch
	}
}

// src/build/Config.zig version block. Dirty state is exposed separately, as
// the original does; it does not add an invented semantic-version suffix.
pub fn version_from_git(base string, git GitVersion) !string {
	if tag := git.tag {
		if tag != 'tip' {
			if tag != base && tag != 'v${base}' {
				return error('tagged releases must match ${base} or v${base}')
			}
			return base
		}
	}
	return '${base}-${git.branch}+${git.short_hash}'
}

pub fn read_version_file(root string) !string {
	path := os.join_path(root, 'VERSION')
	if !os.is_file(path) {
		return error('missing VERSION file at ${path}')
	}
	version := os.read_file(path)!.trim_space()
	if version.len == 0 {
		return error('VERSION file is empty: ${path}')
	}
	return version
}

pub fn read_vmod_version(root string) !string {
	path := os.join_path(root, 'v.mod')
	if !os.is_file(path) {
		return error('missing v.mod file at ${path}')
	}
	for line in os.read_lines(path)! {
		trimmed := line.trim_space()
		if trimmed.starts_with('version:') {
			raw := trimmed.all_after(':').trim_space()
			if raw.len >= 2 && ((raw.starts_with("'") && raw.ends_with("'"))
				|| (raw.starts_with('"') && raw.ends_with('"'))) {
				return raw[1..raw.len - 1]
			}
			return error('invalid version entry in v.mod: ${trimmed}')
		}
	}
	return error('version field not found in v.mod: ${path}')
}

pub fn check_version_sync(root string) !string {
	version := read_version_file(root)!
	vmod_version := read_vmod_version(root)!
	if version != vmod_version {
		return error('VERSION (${version}) does not match v.mod (${vmod_version})')
	}
	return version
}

pub fn detect_version(root string, base string) !string {
	git := detect_git_version(root) or {
		if err.msg() in ['GitNotFound', 'GitNotRepository'] { return '${base}-dev+0000000' }
		return err
	}
	return version_from_git(base, git)
}
