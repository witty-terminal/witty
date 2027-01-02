module cli

struct HelpEntry {
	keys string
	help string
}

pub fn (mut self Preview) draw_screen(mut screen TuiScreen) ! {
	screen.clear()
	list_width := min_int(32, int(screen.width))
	win_h := int(screen.height)
	mut highlight := ?u16(none)
	if mouse := self.mouse {
		self.mouse = none
		if self.mode == .normal {
			if mouse.button == .wheel_up {
				self.up(1)
			}
			if mouse.button == .wheel_down {
				self.down(1)
			}
			if int(mouse.col) < list_width && int(mouse.row) < win_h {
				if mouse.button == .left && mouse.typ == .release {
					selection := self.window + uint(mouse.row)
					if selection < uint(self.filtered.len) {
						self.current = selection
					}
				}
				highlight = mouse.row
			}
		}
	}
	if self.filtered.len == 0 || win_h == 0 {
		self.current = 0
		self.window = 0
	} else {
		start := self.window
		last_index := self.window + uint(win_h) - 1
		if self.current > last_index {
			self.window = self.current - uint(win_h) + 1
		}
		if self.current < start {
			self.window = self.current
		}
		if self.window >= uint(self.filtered.len) {
			self.window = uint(self.filtered.len - 1)
		}
	}
	std := self.ui_standard()
	screen.fill_rect(0, 0, list_width, win_h, TuiCell{
		style: std
	})
	for row := 0; row < win_h; row++ {
		index := self.window + uint(row)
		if index >= uint(self.filtered.len) {
			break
		}
		theme := self.themes[self.filtered[index]]
		selected := index == self.current
		style := if selected {
			self.ui_selected()
		} else if h := highlight {
			if int(h) == row {
				self.ui_highlighted()
			} else {
				std
			}
		} else {
			std
		}
		if selected {
			screen.print_text(0, row, list_width, win_h, '❯ ', style, '')
		}
		screen.print_text(2, row, list_width, win_h, theme.theme, style, theme.to_uri())
		if selected && list_width >= 4 {
			for col := 2 + theme.theme.len; col < list_width - 2; col++ {
				screen.write_cell(u16(col), u16(row), TuiCell{
					text:  ' '
					style: style
				})
			}
			screen.print_text(list_width - 2, row, list_width, win_h, ' ❮', style, '')
		}
	}
	self.draw_preview_screen(mut screen, list_width)!
	match self.mode {
		.normal {
			screen.cursor_vis = false
		}
		.help {
			screen.cursor_vis = false
			bw := min_int(60, int(screen.width))
			bh := min_int(22, win_h)
			bx := max_int(int(screen.width) / 2 - bw / 2, 0)
			by := max_int(win_h / 2 - bh / 2, 0)
			screen.fill_rect(bx, by, bw, bh, TuiCell{
				style: std
			})
			screen.draw_box(bx, by, bw, bh, std)
			for i, entry in preview_help_entries() {
				row := by + i + 1
				if row >= by + bh - 1 {
					break
				}
				screen.print_text(bx + 2, row, bx + bw - 1, by + bh - 1, entry.keys, std, '')
				screen.print_text(bx + 15, row, bx + bw - 1, by + bh - 1, '-', std, '')
				screen.print_text(bx + 17, row, bx + bw - 1, by + bh - 1, entry.help, std, '')
			}
		}
		.search {
			if int(screen.width) >= 40 && win_h >= 5 {
				bx := 20
				by := win_h - 5
				bw := int(screen.width) - 40
				bh := 3
				screen.fill_rect(bx, by, bw, bh, TuiCell{
					style: std
				})
				screen.draw_box(bx, by, bw, bh, std)
				query := self.text_input.get_text()
				screen.print_text(bx + 1, by + 1, bx + bw - 1, by + bh - 1, query, std, '')
				cursor_x := min_int(bx + 1 + query.runes().len, bx + bw - 2)
				screen.cursor_vis = true
				screen.cursor_row = u16(by + 1)
				screen.cursor_col = u16(cursor_x)
			}
		}
		.save {
			if self.filtered.len > 0 {
				screen.cursor_vis = false
				bw := min_int(92, int(screen.width))
				bh := min_int(17, win_h)
				bx := max_int(int(screen.width) / 2 - bw / 2, 0)
				by := max_int(win_h / 2 - bh / 2, 0)
				screen.fill_rect(bx, by, bw, bh, TuiCell{
					style: std
				})
				screen.draw_box(bx, by, bw, bh, std)
				theme := self.themes[self.filtered[self.current]]
				for i, line in preview_save_instructions(theme.theme) {
					row := by + i + 1
					if row >= by + bh - 1 {
						break
					}
					screen.print_text(bx + 2, row, bx + bw - 1, by + bh - 1, line, std, '')
				}
			}
		}
	}
}

fn preview_help_entries() []HelpEntry {
	return [
		HelpEntry{ keys: '^C, q, ESC', help: 'Quit.' },
		HelpEntry{ keys: 'F1, ?, ^H', help: 'Toggle help window.' },
		HelpEntry{ keys: 'f', help: 'Cycle through theme filters.' },
		HelpEntry{ keys: 'k, ↑', help: 'Move up 1 theme.' },
		HelpEntry{ keys: 'ScrollUp', help: 'Move up 1 theme.' },
		HelpEntry{ keys: 'PgUp', help: 'Move up 20 themes.' },
		HelpEntry{ keys: 'j, ↓', help: 'Move down 1 theme.' },
		HelpEntry{ keys: 'ScrollDown', help: 'Move down 1 theme.' },
		HelpEntry{ keys: 'PgDown', help: 'Move down 20 themes.' },
		HelpEntry{ keys: 'h, x', help: 'Show palette numbers in hexadecimal.' },
		HelpEntry{ keys: 'd', help: 'Show palette numbers in decimal.' },
		HelpEntry{ keys: 'c', help: 'Copy theme name to the clipboard.' },
		HelpEntry{ keys: 'C', help: 'Copy theme path to the clipboard.' },
		HelpEntry{ keys: 'Home', help: 'Go to the start of the list.' },
		HelpEntry{ keys: 'End', help: 'Go to the end of the list.' },
		HelpEntry{ keys: '/', help: 'Start search.' },
		HelpEntry{ keys: '^X, ^/', help: 'Clear search.' },
		HelpEntry{ keys: '⏎', help: 'Save theme or close search window.' },
		HelpEntry{ keys: 'w', help: 'Write theme to auto config file.' },
	]
}

fn preview_save_instructions(theme string) []string {
	return [
		'To apply this theme, add the following line to your Witty configuration:',
		'',
		'theme = ${theme}',
		'',
		'Save the configuration file and then reload it to apply the new theme.',
		'',
		"Or press 'w' to write an auto theme file to your system's preferred default config path.",
		'Then add the following line to your Witty configuration and reload:',
		'',
		'config-file = ?auto/theme.witty',
		'',
		'For more information, see the Witty repository:',
		'',
		'https://github.com/witty-terminal/witty',
	]
}
