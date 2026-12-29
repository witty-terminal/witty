module renderer

import input
import terminal

fn link_test_state() !terminal.RenderState {
	mut term := terminal.Terminal.init(terminal.Options{ cols: 5, rows: 3 })!
	mut stream := term.vt_stream()
	stream.next_slice('1ABCD2EFGH\r\n3IJKL'.bytes())!
	stream.deinit()
	mut state := terminal.RenderState.empty()
	state.update(mut term)
	term.deinit()
	return state
}

fn test_render_cell_map() ! {
	mut state := link_test_state()!
	defer {
		state.deinit()
	}
	mut links := LinkSet.from_config([
		input.Link{ regex: 'AB', action: .open, highlight: input.LinkHighlightAlways{} },
		input.Link{ regex: 'EF', action: .open, highlight: input.LinkHighlightAlways{} },
	])!
	defer {
		links.deinit()
	}
	mut result := terminal.CellSet{}
	links.render_cell_map(mut result, &state, none, input.Mods{})!
	assert !result[u64(0) << 32 | 0]
	assert result[u64(0) << 32 | 1]
	assert result[u64(0) << 32 | 2]
	assert !result[u64(0) << 32 | 3]
	assert result[u64(1) << 32 | 1]
	assert !result[u64(2) << 32 | 1]
}

fn test_render_cell_map_hover() ! {
	mut state := link_test_state()!
	defer {
		state.deinit()
	}
	mut links := LinkSet.from_config([
		input.Link{ regex: 'AB', action: .open, highlight: input.LinkHighlightHover{} },
		input.Link{ regex: 'EF', action: .open, highlight: input.LinkHighlightAlways{} },
	])!
	defer {
		links.deinit()
	}
	mut result := terminal.CellSet{}
	links.render_cell_map(mut result, &state, none, input.Mods{})!
	assert !result[u64(0) << 32 | 1]
	assert result[u64(1) << 32 | 1]

	result = terminal.CellSet{}
	links.render_cell_map(mut result, &state, terminal.Coordinate{ x: 1, y: 0 }, input.Mods{})!
	assert result[u64(0) << 32 | 1]
	assert result[u64(0) << 32 | 2]
	assert result[u64(1) << 32 | 1]
}

fn test_render_cell_map_defers_regex_compile_until_active_highlight() ! {
	mut state := link_test_state()!
	defer {
		state.deinit()
	}
	ctrl_mods := input.Mods.init(false, true, false, false, false, false, input.SideInfo{})
	mut links := LinkSet.from_config([
		input.Link{
			regex:     'AB'
			action:    .open
			highlight: input.LinkHighlightHoverMods{
				mods: ctrl_mods
			}
		},
		input.Link{
			regex:     'EF'
			action:    .open
			highlight: input.LinkHighlightAlwaysMods{
				mods: input.Mods.init(true, false, false, false, false, false, input.SideInfo{})
			}
		},
	])!
	defer {
		links.deinit()
	}
	assert links.links.len == 2
	assert !links.has_compiled_links()

	// When neither hover nor modifier state matches, no regex should compile.
	mut result := terminal.CellSet{}
	links.render_cell_map(mut result, &state, none, input.Mods{})!
	assert result.len == 0
	assert !links.has_compiled_links()

	// Hovering over 'AB' with Ctrl held compiles only the matching rule.
	links.render_cell_map(mut result, &state, terminal.Coordinate{ x: 1, y: 0 }, ctrl_mods)!
	assert links.links[0].compiled
	assert !links.links[1].compiled
	assert result[u64(0) << 32 | 1]
	assert result[u64(0) << 32 | 2]

	links.deinit()
	assert !links.has_compiled_links()
}

fn test_render_cell_map_modifiers() ! {
	mut state := link_test_state()!
	defer {
		state.deinit()
	}
	mut links := LinkSet.from_config([
		input.Link{
			regex:     'EF'
			action:    .open
			highlight: input.LinkHighlightAlwaysMods{
				mods: input.Mods.init(false, true, false, false, false, false, input.SideInfo{})
			}
		},
	])!
	defer {
		links.deinit()
	}
	mut result := terminal.CellSet{}
	links.render_cell_map(mut result, &state, none, input.Mods{})!
	assert result.len == 0
	links.render_cell_map(mut result, &state, none, input.Mods.init(false, true, false, false, false, false, input.SideInfo{}))!
	assert result[u64(1) << 32 | 1]
}
