module agent

import json2
import os
import security
import strings

pub const context_schema_version = 'witty-agent-context/v1'

pub enum ContextExportFormat as u8 {
	json
	markdown
	plain_text
}

pub struct GitContextSummary {
pub:
	is_repo  bool
	root     string
	branch   string
	head_sha string
	dirty    bool
	summary  string
}

pub struct BuildContextSummary {
pub:
	systems []string
	summary string
}

pub struct ExportedCommandBlock {
pub:
	id                 u64
	aid                string
	phase              string
	cwd                string
	command            string
	output             string
	output_total_bytes u64
	output_truncated   bool
	has_exit_code      bool
	exit_code          int
	failed             bool
	duration_ms        i64
	prompt_row         i64
	output_start_row   i64
	end_row            i64
}

pub struct AgentContextSnapshot {
pub:
	schema_version       string = context_schema_version
	local_only           bool   = true
	provider_hint        string = 'local'
	redacted             bool   = true
	cwd                  string
	total_tracked_blocks int
	failed_block_count   int
	git                  GitContextSummary
	build                BuildContextSummary
	blocks               []ExportedCommandBlock
}

pub struct ContextExportOptions {
pub:
	max_blocks            int = 10
	failed_only           bool
	include_output        bool                = true
	include_git_context   bool                = true
	include_build_context bool                = true
	format                ContextExportFormat = .json
	provider_hint         string              = 'local'
	redaction             RedactionPolicy     = default_redaction_policy()
	approval              ExportApproval
}

// collect_local_git_context inspects local git metadata in cwd without any
// network operations. Returns an empty summary when cwd is not in a repo.
pub fn collect_local_git_context(cwd string, policy RedactionPolicy) GitContextSummary {
	if cwd.len == 0 || !os.is_dir(cwd) {
		return GitContextSummary{}
	}
	if !has_git_ancestor(cwd) {
		return GitContextSummary{}
	}
	git_exe := os.find_abs_path_of_executable('git') or { return GitContextSummary{} }
	if git_exe.len == 0 {
		return GitContextSummary{}
	}
	top_res := run_local_git(git_exe, cwd, ['rev-parse', '--show-toplevel']) or {
		return GitContextSummary{}
	}
	root := top_res.trim_space()
	if root.len == 0 {
		return GitContextSummary{}
	}
	branch := (run_local_git(git_exe, cwd, ['rev-parse', '--abbrev-ref', 'HEAD']) or { '' }).trim_space()
	head_sha := (run_local_git(git_exe, cwd, ['rev-parse', '--short', 'HEAD']) or { '' }).trim_space()
	status_out := run_local_git(git_exe, cwd, ['status', '--porcelain=v1']) or { '' }
	dirty := status_out.trim_space().len > 0

	safe_root := if policy.redact_private_paths {
		home := if policy.home_dir.len > 0 { policy.home_dir } else { os.home_dir() }
		security.redact_private_paths(security.sanitize_uri_for_display(root), home)
	} else {
		security.sanitize_uri_for_display(root)
	}
	safe_branch := security.sanitize_uri_for_display(branch)
	safe_sha := security.sanitize_uri_for_display(head_sha)
	dirty_label := if dirty { 'dirty' } else { 'clean' }
	summary := if safe_branch.len > 0 {
		'${safe_branch}@${safe_sha} (${dirty_label})'
	} else {
		'git (${dirty_label})'
	}
	return GitContextSummary{
		is_repo:  true
		root:     safe_root
		branch:   safe_branch
		head_sha: safe_sha
		dirty:    dirty
		summary:  summary
	}
}

fn has_git_ancestor(cwd string) bool {
	mut cur := cwd
	for depth := 0; depth < 64 && cur.len > 0; depth++ {
		if os.exists(os.join_path(cur, '.git')) {
			return true
		}
		parent := os.dir(cur)
		if parent == cur || parent.len == 0 {
			break
		}
		cur = parent
	}
	return false
}

fn run_local_git(git_exe string, cwd string, sub_args []string) !string {
	mut proc := os.new_process(git_exe)
	mut args := ['-C', cwd]
	args << sub_args
	proc.set_args(args)
	proc.set_redirect_stdio()
	proc.run()
	if proc.status == .aborted {
		proc.close()
		return error('failed to start git')
	}
	out := proc.stdout_slurp()
	_ = proc.stderr_slurp()
	proc.wait()
	ok := proc.status == .exited && proc.code == 0
	proc.close()
	if !ok {
		return error('git command failed')
	}
	return out
}

// collect_local_build_context inspects local project markers in cwd using
// filesystem existence checks only.
pub fn collect_local_build_context(cwd string) BuildContextSummary {
	if cwd.len == 0 || !os.is_dir(cwd) {
		return BuildContextSummary{}
	}
	markers := [
		'v.mod',
		'Makefile',
		'build.zig',
		'Cargo.toml',
		'package.json',
		'pyproject.toml',
		'go.mod',
		'CMakeLists.txt',
	]
	mut found := []string{}
	for m in markers {
		if os.exists(os.join_path(cwd, m)) {
			found << m
		}
	}
	return BuildContextSummary{
		systems: found
		summary: if found.len > 0 { found.join(', ') } else { '' }
	}
}

// build_context_snapshot builds a provider-independent, local-first, and
// redacted snapshot of recent or failed terminal command blocks.
pub fn build_context_snapshot(tracker &BlockTracker, opts ContextExportOptions) !AgentContextSnapshot {
	validate_local_export(opts.redaction, opts.approval)!
	limit := if opts.max_blocks > 0 { opts.max_blocks } else { 10 }
	raw_blocks := if opts.failed_only {
		tracker.failed_blocks(limit)
	} else {
		tracker.recent_blocks(limit)
	}
	redacted_blocks := redact_blocks(raw_blocks, opts.redaction)
	mut exported := []ExportedCommandBlock{cap: redacted_blocks.len}
	for b in redacted_blocks {
		has_code := b.exit_code != none
		code := b.exit_code or { 0 }
		exported << ExportedCommandBlock{
			id:                 b.id
			aid:                b.aid
			phase:              b.phase.str()
			cwd:                b.cwd
			command:            b.command
			output:             if opts.include_output { b.output } else { '' }
			output_total_bytes: b.output_total_bytes
			output_truncated:   b.output_truncated
			has_exit_code:      has_code
			exit_code:          code
			failed:             b.failed()
			duration_ms:        b.duration_ms
			prompt_row:         b.prompt_row
			output_start_row:   b.output_start_row
			end_row:            b.end_row
		}
	}

	raw_cwd := tracker.current_cwd()
	safe_cwd := if opts.redaction.redact_private_paths {
		home := if opts.redaction.home_dir.len > 0 {
			opts.redaction.home_dir
		} else {
			os.home_dir()
		}
		security.redact_private_paths(security.sanitize_uri_for_display(raw_cwd), home)
	} else {
		security.sanitize_uri_for_display(raw_cwd)
	}
	git_ctx := if opts.include_git_context {
		collect_local_git_context(raw_cwd, opts.redaction)
	} else {
		GitContextSummary{}
	}
	build_ctx := if opts.include_build_context {
		collect_local_build_context(raw_cwd)
	} else {
		BuildContextSummary{}
	}

	all_blocks := tracker.blocks()
	mut failed_cnt := 0
	for b in all_blocks {
		if b.failed() {
			failed_cnt++
		}
	}
	provider := if opts.provider_hint.len > 0 {
		security.sanitize_uri_for_display(opts.provider_hint)
	} else {
		'local'
	}
	redacted_flag := opts.redaction.redact_secrets && opts.redaction.redact_private_paths
		&& opts.redaction.redact_env

	return AgentContextSnapshot{
		schema_version:       context_schema_version
		local_only:           true
		provider_hint:        provider
		redacted:             redacted_flag
		cwd:                  safe_cwd
		total_tracked_blocks: all_blocks.len
		failed_block_count:   failed_cnt
		git:                  git_ctx
		build:                build_ctx
		blocks:               exported
	}
}

pub fn export_context_json(snapshot AgentContextSnapshot) string {
	return json2.encode(snapshot, escape_unicode: true, time_as_unix: true)
}

pub fn export_context_markdown(snapshot AgentContextSnapshot) string {
	mut sb := strings.new_builder(512)
	sb.write_string('# Terminal Context (${snapshot.schema_version})\n')
	sb.write_string('- Local only: ${snapshot.local_only}\n')
	sb.write_string('- Redacted: ${snapshot.redacted}\n')
	if snapshot.cwd.len > 0 {
		sb.write_string('- CWD: `${snapshot.cwd}`\n')
	}
	if snapshot.git.is_repo {
		sb.write_string('- Git: `${snapshot.git.summary}`\n')
	}
	if snapshot.build.summary.len > 0 {
		sb.write_string('- Build markers: `${snapshot.build.summary}`\n')
	}
	sb.write_string('- Tracked blocks: ${snapshot.total_tracked_blocks} (failed: ${snapshot.failed_block_count})\n')

	for b in snapshot.blocks {
		exit_str := if b.has_exit_code { '${b.exit_code}' } else { 'n/a' }
		sb.write_string('\n## Block #${b.id} (exit=${exit_str}, duration=${b.duration_ms}ms, phase=${b.phase})\n')
		if b.cwd.len > 0 {
			sb.write_string('CWD: `${b.cwd}`\n')
		}
		if b.command.len > 0 {
			sb.write_string('```sh\n${b.command}\n```\n')
		}
		if b.output.len > 0 {
			sb.write_string('```text\n${b.output}\n```\n')
		}
		if b.output_truncated {
			sb.write_string('_Output truncated (${b.output_total_bytes} total bytes observed)_\n')
		}
	}
	return sb.str()
}

pub fn export_context_text(snapshot AgentContextSnapshot) string {
	mut sb := strings.new_builder(512)
	sb.write_string('Terminal Context (${snapshot.schema_version}) local_only=${snapshot.local_only} redacted=${snapshot.redacted}\n')
	if snapshot.cwd.len > 0 {
		sb.write_string('CWD: ${snapshot.cwd}\n')
	}
	if snapshot.git.is_repo {
		sb.write_string('Git: ${snapshot.git.summary}\n')
	}
	if snapshot.build.summary.len > 0 {
		sb.write_string('Build: ${snapshot.build.summary}\n')
	}
	for b in snapshot.blocks {
		exit_str := if b.has_exit_code { '${b.exit_code}' } else { 'n/a' }
		sb.write_string('\n--- Block #${b.id} exit=${exit_str} duration=${b.duration_ms}ms ---\n')
		if b.command.len > 0 {
			sb.write_string('$ ${b.command}\n')
		}
		if b.output.len > 0 {
			sb.write_string('${b.output}\n')
		}
		if b.output_truncated {
			sb.write_string('[truncated: ${b.output_total_bytes} bytes total]\n')
		}
	}
	return sb.str()
}

// export_context validates explicit local export approval, constructs a redacted
// context snapshot, and formats it in the requested provider-independent format.
pub fn export_context(tracker &BlockTracker, opts ContextExportOptions) !string {
	snapshot := build_context_snapshot(tracker, opts)!
	return match opts.format {
		.json { export_context_json(snapshot) }
		.markdown { export_context_markdown(snapshot) }
		.plain_text { export_context_text(snapshot) }
	}
}

// export_last_block_output returns the redacted output of the latest completed
// (or active) block after enforcing explicit user approval.
pub fn export_last_block_output(tracker &BlockTracker, policy RedactionPolicy, approval ExportApproval) !string {
	validate_local_export(policy, approval)!
	block := tracker.last_completed() or {
		tracker.active_block() or { return error('no command block available') }
	}
	redacted := redact_block(block, policy)
	return redacted.output
}

// write_local_context_file writes a previously exported context payload to a
// local file with owner-only permissions (0o600), requiring explicit approval.
pub fn write_local_context_file(path string, payload string, policy RedactionPolicy, approval ExportApproval) !string {
	validate_local_export(policy, approval)!
	if approval.destination != .local_file {
		return error('file export requires local_file export destination')
	}
	canon := security.canonicalize_path(path)!
	dir := os.dir(canon)
	if dir.len > 0 {
		os.mkdir_all(dir)!
		$if !windows {
			os.chmod(dir, 0o700)!
		}
	}
	os.write_file(canon, payload)!
	$if !windows {
		os.chmod(canon, 0o600)!
	}
	return canon
}
