module agent

import json2
import os

fn make_test_tracker(cwd string) BlockTracker {
	mut tracker := BlockTracker.new(BlockTrackerConfig{
		max_blocks:             16
		max_block_output_bytes: 4096
	})
	tracker.set_cwd(cwd)

	// Block 1: successful build with private path & secret in command
	tracker.handle_osc133_raw('A', 1000, 1) or { panic(err) }
	tracker.handle_osc133_raw('B', 1010, 1) or { panic(err) }
	tracker.set_command_text('GITHUB_TOKEN=ghp_1234567890abcdef make check')
	tracker.handle_osc133_raw('C', 1020, 2) or { panic(err) }
	tracker.append_output('build ok in ${cwd}\n')
	tracker.handle_osc133_raw('D;0', 1120, 3) or { panic(err) }

	// Block 2: failed test with Bearer token in output
	tracker.handle_osc133_raw('A', 1200, 4) or { panic(err) }
	tracker.handle_osc133_raw('B', 1210, 4) or { panic(err) }
	tracker.set_command_text('v test failing_test.v')
	tracker.handle_osc133_raw('C', 1220, 5) or { panic(err) }
	tracker.append_output('FAIL Authorization: Bearer supersecret999\n')
	tracker.handle_osc133_raw('D;1', 1420, 8) or { panic(err) }

	return tracker
}

fn test_export_requires_explicit_user_approval_and_has_no_network_imports() {
	base := os.join_path(os.temp_dir(), 'witty-agent-ctx-test-${os.getpid()}')
	os.rmdir_all(base) or {}
	os.mkdir_all(base) or { panic(err) }
	defer {
		os.rmdir_all(base) or {}
	}
	tracker := make_test_tracker(base)
	policy := RedactionPolicy{
		home_dir:                  base
		redact_secrets:            true
		redact_private_paths:      true
		redact_env:                true
		strip_ansi_escapes:        true
		require_explicit_approval: true
	}

	if _ := export_context(&tracker, ContextExportOptions{
		redaction: policy
		approval:  ExportApproval{ approved_by_user: false }
	}) {
		assert false, 'expected export_context without user approval to fail'
	}

	if _ := export_last_block_output(&tracker, policy, ExportApproval{ approved_by_user: false }) {
		assert false, 'expected export_last_block_output without user approval to fail'
	}

	// Verify agent/ source files contain zero network imports.
	for name in ['blocks.v', 'privacy.v', 'context.v'] {
		src := os.read_file(os.join_path(@VMODROOT, 'modules', 'agent', name)) or {
			os.read_file(os.join_path('agent', name)) or { panic(err) }
		}
		assert !src.contains('import net')
	}
}

fn test_export_json_markdown_text_and_local_file_with_git_build_context() {
	base := os.join_path(os.temp_dir(), 'witty-agent-repo-${os.getpid()}')
	repo := os.join_path(base, 'alice', 'project')
	os.rmdir_all(base) or {}
	os.mkdir_all(repo) or { panic(err) }
	defer {
		os.rmdir_all(base) or {}
	}
	os.write_file(os.join_path(repo, 'v.mod'), "Module {\n\tname: 'demo'\n}\n") or { panic(err) }
	os.write_file(os.join_path(repo, 'Makefile'), 'all:\n\techo ok\n') or { panic(err) }

	if git_exe := os.find_abs_path_of_executable('git') {
		_ = run_local_git(git_exe, repo, ['init', '-q']) or { '' }
		_ = run_local_git(git_exe, repo, ['config', 'user.email', 'test@example.com']) or { '' }
		_ = run_local_git(git_exe, repo, ['config', 'user.name', 'Test']) or { '' }
		_ = run_local_git(git_exe, repo, ['add', 'v.mod', 'Makefile']) or { '' }
		_ = run_local_git(git_exe, repo, ['commit', '-q', '-m', 'init']) or { '' }
	}

	tracker := make_test_tracker(repo)
	policy := RedactionPolicy{
		home_dir:                  os.join_path(base, 'alice')
		redact_secrets:            true
		redact_private_paths:      true
		redact_env:                true
		strip_ansi_escapes:        true
		require_explicit_approval: true
	}

	json_out := export_context(&tracker, ContextExportOptions{
		max_blocks:    10
		failed_only:   false
		format:        .json
		provider_hint: 'veasel'
		redaction:     policy
		approval:      ExportApproval{
			approved_by_user: true
			destination:      .local_agent_pipe
		}
	}) or { panic(err) }
	assert !json_out.contains('ghp_1234567890abcdef')
	assert !json_out.contains('supersecret999')
	assert !json_out.contains(os.join_path(base, 'alice'))

	decoded := json2.decode[AgentContextSnapshot](json_out) or { panic(err) }
	assert decoded.schema_version == context_schema_version
	assert decoded.local_only
	assert decoded.provider_hint == 'veasel'
	assert decoded.redacted
	assert decoded.cwd == os.join_path('~', 'project')
	assert decoded.total_tracked_blocks == 2
	assert decoded.failed_block_count == 1
	assert decoded.blocks.len == 2
	assert decoded.blocks[1].failed
	assert decoded.blocks[1].exit_code == 1
	assert decoded.build.systems == ['v.mod', 'Makefile']

	md_out := export_context(&tracker, ContextExportOptions{
		max_blocks:  10
		failed_only: true
		format:      .markdown
		redaction:   policy
		approval:    ExportApproval{
			approved_by_user: true
			destination:      .local_stdout
		}
	}) or { panic(err) }
	assert md_out.contains('## Block #2 (exit=1, duration=200ms, phase=completed)')
	assert !md_out.contains('## Block #1')
	assert !md_out.contains('supersecret999')

	txt_out := export_context(&tracker, ContextExportOptions{
		max_blocks:  1
		failed_only: false
		format:      .plain_text
		redaction:   policy
		approval:    ExportApproval{
			approved_by_user: true
			destination:      .local_stdout
		}
	}) or { panic(err) }
	assert txt_out.contains('--- Block #2 exit=1 duration=200ms ---')
	assert txt_out.contains('$ v test failing_test.v')

	out_file := os.join_path(base, 'exports', 'ctx.json')
	written := write_local_context_file(out_file, json_out, policy, ExportApproval{
		approved_by_user: true
		destination:      .local_file
	}) or { panic(err) }
	assert os.exists(written)
	assert os.read_file(written) or { '' } == json_out
	$if !windows {
		mode := os.inode(written).bitmask()
		assert (mode & 0o777) == 0o600
	}
}
