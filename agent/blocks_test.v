module agent

import osc

fn test_osc133_full_lifecycle_and_exit_code_duration() {
	mut tracker := BlockTracker.new(BlockTrackerConfig{
		max_blocks:             16
		max_block_output_bytes: 1024
	})
	tracker.set_cwd('file://localhost/tmp/project%20one')
	assert tracker.current_cwd() == '/tmp/project one'

	tracker.handle_osc133_raw('A;aid=shell-1', 1000, 5) or { panic(err) }
	active1 := tracker.active_block() or {
		assert false, 'expected active block in prompt phase'
		return
	}
	assert active1.phase == .prompt
	assert active1.aid == 'shell-1'
	assert active1.cwd == '/tmp/project one'
	assert active1.prompt_row == 5

	tracker.handle_osc133_raw('B', 1050, 5) or { panic(err) }
	tracker.append_input('make ta')
	tracker.append_input('\x7fest')
	tracker.append_input(' check')
	active2 := tracker.active_block() or { panic('missing active block') }
	assert active2.phase == .input
	assert active2.command == 'make test check'

	tracker.handle_osc133_raw('C', 1100, 6) or { panic(err) }
	tracker.append_output('running tests...\n')
	tracker.append_output('ok 1\n')
	active3 := tracker.active_block() or { panic('missing running block') }
	assert active3.phase == .running
	assert active3.output_start_row == 6

	tracker.handle_osc133_raw('D;0', 1350, 12) or { panic(err) }
	assert tracker.active_block() == none
	assert tracker.block_count() == 1

	done := tracker.last_completed() or { panic('missing completed block') }
	assert done.phase == .completed
	assert done.command == 'make test check'
	assert done.output == 'running tests...\nok 1\n'
	assert done.exit_code? == 0
	assert !done.failed()
	assert done.duration_ms == 250
	assert done.prompt_row == 5
	assert done.output_start_row == 6
	assert done.end_row == 12
}

fn test_osc133_failed_command_interrupted_and_fresh_line() {
	mut tracker := BlockTracker.new(BlockTrackerConfig{})
	tracker.handle_osc133(osc.SemanticPrompt{ action: .prompt_start }, 100, 1)
	tracker.handle_osc133(osc.SemanticPrompt{ action: .end_prompt_start_input_terminate_eol }, 110, 1)
	tracker.set_command_text('sleep 999')
	tracker.handle_osc133(osc.SemanticPrompt{ action: .end_input_start_output }, 120, 2)
	tracker.append_output('partial output')
	// OSC 133;L should not terminate or disrupt the running block.
	tracker.handle_osc133(osc.SemanticPrompt{ action: .fresh_line }, 130, 2)
	assert tracker.active_block()?.phase == .running

	// Interrupted running block superseded by 133;A is recorded as cancelled.
	tracker.handle_osc133(osc.SemanticPrompt{ action: .fresh_line_new_prompt }, 200, 3)
	assert tracker.block_count() == 1
	cancelled := tracker.last_completed() or { panic('expected cancelled block') }
	assert cancelled.phase == .cancelled
	assert cancelled.duration_ms == 80
	assert cancelled.output == 'partial output'

	// Run a failing command via 133;N -> B -> C -> D;127.
	tracker.handle_osc133_raw('N', 210, 4) or { panic(err) }
	tracker.handle_osc133_raw('B', 220, 4) or { panic(err) }
	tracker.set_command_text('nonexistent_cmd')
	tracker.handle_osc133_raw('C', 230, 5) or { panic(err) }
	tracker.append_output('command not found\n')
	tracker.handle_osc133_raw('D;127', 245, 6) or { panic(err) }

	failed := tracker.failed_blocks(10)
	assert failed.len == 1
	assert failed[0].exit_code? == 127
	assert failed[0].failed()
	assert failed[0].duration_ms == 15
}

fn test_bounded_output_capture_on_flood_never_exceeds_cap() {
	cap := 256
	mut tracker := BlockTracker.new(BlockTrackerConfig{
		max_blocks:             4
		max_block_output_bytes: cap
		keep_tail_on_overflow:  true
	})
	tracker.handle_osc133_raw('A', 10, 0) or { panic(err) }
	tracker.handle_osc133_raw('B', 11, 0) or { panic(err) }
	tracker.set_command_text('yes flood')
	tracker.handle_osc133_raw('C', 12, 1) or { panic(err) }

	tracker.append_output('HEAD_MARKER:')
	chunk := '0123456789abcdef'.repeat(256) // 4 KiB per chunk
	for _ in 0 .. 128 {
		// 512 KiB flood into a 256-byte cap
		tracker.append_output(chunk)
	}
	tracker.append_output(':TAIL_ERROR_MARKER')
	tracker.handle_osc133_raw('D;1', 500, 1000) or { panic(err) }

	block := tracker.last_completed() or { panic('missing block') }
	assert block.output_truncated
	assert block.output_total_bytes == u64('HEAD_MARKER:'.len + 128 * chunk.len + ':TAIL_ERROR_MARKER'.len)
	assert block.output.len <= cap
	assert block.output.contains('HEAD_MARKER:')
	assert block.output.contains('...[truncated]...')
	assert block.output.contains(':TAIL_ERROR_MARKER')
}

fn test_bounded_ring_eviction_by_count_and_total_bytes() {
	mut tracker := BlockTracker.new(BlockTrackerConfig{
		max_blocks:             3
		max_block_output_bytes: 128
		max_total_output_bytes: 200
	})
	for i in 1 .. 6 {
		ts := i64(i * 100)
		tracker.handle_osc133_raw('A', ts, i) or { panic(err) }
		tracker.handle_osc133_raw('B', ts + 5, i) or { panic(err) }
		tracker.set_command_text('cmd-${i}')
		tracker.handle_osc133_raw('C', ts + 10, i) or { panic(err) }
		tracker.append_output('x'.repeat(90))
		tracker.handle_osc133_raw('D;0', ts + 20, i) or { panic(err) }
	}
	// Total output cap is 200 bytes, and each block has 90 bytes, so at most 2 blocks remain.
	assert tracker.block_count() == 2
	assert tracker.total_output_bytes() <= 200
	assert tracker.evicted_count() == 3
	blocks := tracker.blocks()
	assert blocks[0].command == 'cmd-4'
	assert blocks[1].command == 'cmd-5'
}
