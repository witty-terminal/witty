module cli

import configpkg

pub fn (mut self Preview) draw_preview_screen(mut screen TuiScreen, x_off int) ! {
	width := max_int(int(screen.width) - x_off, 0)
	height := int(screen.height)
	right := x_off + width
	if self.filtered.len == 0 {
		std := self.ui_standard()
		screen.fill_rect(0, 0, int(screen.width), height, TuiCell{
			style: std
		})
		screen.print_text(max_int(int(screen.width) / 2 - 7, 0), max_int(height / 2 - 1, 0),
			int(screen.width), height, 'No theme found!', std, '')
		return
	}

	theme := self.themes[self.filtered[self.current]]
	mut config := configpkg.Config.default_config()
	config.load_file(theme.path) or {
		std := self.ui_standard()
		err_style := self.ui_err()
		screen.fill_rect(x_off, 0, width, height, TuiCell{
			style: std
		})
		middle := height / 2
		text := 'Unable to open ${theme.theme} from:'
		screen.print_text(x_off + max_int((width - text.len) / 2, 0), max_int(middle - 1, 0),
			right, height, text, err_style, '')
		screen.print_text(x_off + max_int((width - theme.path.len) / 2, 0), middle, right, height,
			theme.path, err_style, theme.to_uri())
		err_text := err.msg()
		screen.print_text(x_off + max_int((width - err_text.len) / 2, 0), min_int(middle + 1,
			max_int(height - 1, 0)), right, height, err_text, err_style, '')
		return
	}

	fg := TuiRgb{
		r: config.foreground.r
		g: config.foreground.g
		b: config.foreground.b
	}
	bg := TuiRgb{
		r: config.background.r
		g: config.background.g
		b: config.background.b
	}
	cursor_fg := preview_terminal_color(config.cursor_text, bg)
	cursor_bg := preview_terminal_color(config.cursor_color, fg)
	selection_fg := preview_terminal_color(config.selection_foreground, bg)
	selection_bg := preview_terminal_color(config.selection_background, fg)
	cursor := TuiStyle{
		fg: cursor_fg
		bg: cursor_bg
	}
	standard_selection := TuiStyle{
		fg: selection_fg
		bg: selection_bg
	}
	standard := TuiStyle{
		fg: fg
		bg: bg
	}
	standard_bold := TuiStyle{
		fg:   fg
		bg:   bg
		bold: true
	}
	standard_italic := TuiStyle{
		fg:     fg
		bg:     bg
		italic: true
	}
	standard_bold_italic := TuiStyle{
		fg:     fg
		bg:     bg
		bold:   true
		italic: true
	}
	standard_underline := TuiStyle{
		fg:       fg
		bg:       bg
		ul_style: .single
	}
	standard_double_underline := TuiStyle{
		fg:       fg
		bg:       bg
		ul_style: .double_
	}
	standard_dashed_underline := TuiStyle{
		fg:       fg
		bg:       bg
		ul_style: .dashed
	}
	standard_curly_underline := TuiStyle{
		fg:       fg
		bg:       bg
		ul_style: .curly
	}
	standard_dotted_underline := TuiStyle{
		fg:       fg
		bg:       bg
		ul_style: .dotted
	}

	screen.fill_rect(x_off, 0, width, 4, TuiCell{
		style: standard
	})
	screen.print_text(x_off + max_int((width - theme.theme.len) / 2, 0), 1, right, height,
		theme.theme, standard_bold_italic, theme.to_uri())
	screen.print_text(x_off + max_int((width - theme.path.len) / 2, 0), 2, right, height,
		theme.path, standard, theme.to_uri())

	mut next_row := 4
	if config.diagnostics.len > 0 && next_row < height {
		heading := 'Problems were encountered trying to load the theme:'
		screen.print_text(x_off + max_int((width - heading.len) / 2, 0), next_row, right, height,
			heading, self.ui_err(), '')
		for i, diagnostic in config.diagnostics {
			screen.print_text(x_off + 2, next_row + 2 + i, right, height, diagnostic.format(),
				self.ui_err(), '')
		}
		next_row += 2 + config.diagnostics.len
	}

	screen.fill_rect(x_off, next_row, width, 6, TuiCell{
		style: standard
	})
	for i in 0 .. 16 {
		row := next_row + (i / 8) * 3
		col := x_off + (i % 8) * 8
		if row >= height || col >= right {
			continue
		}
		label := if self.hex { ' ${i:02x}' } else { '${i:3}' }
		screen.print_text(col, row, right, height, label, standard, '')
		palette_style := TuiStyle{
			fg: color_from_palette(config, i)
			bg: bg
		}
		screen.print_text(col + 4, row, right, height, '████', palette_style, '')
		screen.print_text(col + 4, row + 1, right, height, '████', palette_style, '')
	}
	next_row += 6

	color1 := preview_palette_style(config, 1, bg)
	color2 := preview_palette_style(config, 2, bg)
	color3 := preview_palette_style(config, 3, bg)
	color4 := preview_palette_style(config, 4, bg)
	color5 := preview_palette_style(config, 5, bg)
	color6 := preview_palette_style(config, 6, bg)
	color6ul := TuiStyle{
		fg:       color_from_palette(config, 6)
		bg:       bg
		ul_style: .single
	}
	color10 := preview_palette_style(config, 10, bg)
	color12 := preview_palette_style(config, 12, bg)
	color238 := preview_palette_style(config, 238, bg)
	sample_bottom := min_int(next_row + 24, height)
	screen.fill_rect(x_off, next_row, width, 24, TuiCell{
		style: standard
	})
	screen.print_segments_wrapped(x_off, x_off + 2, next_row, right, sample_bottom, [
		TuiSegment{ text: '→', style: color2 },
		TuiSegment{ text: ' ', style: standard },
		TuiSegment{ text: 'bat', style: color4 },
		TuiSegment{ text: ' ', style: standard },
		TuiSegment{ text: 'ziggzagg.zig', style: color6ul },
	])
	screen.print_text(x_off + 2, next_row + 1, right, height,
		'───────┬${'─'.repeat(max_int(width - 10, 0))}', color238, '')
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 2, right, sample_bottom, [
		TuiSegment{ text: '       │ ', style: color238 },
		TuiSegment{ text: 'File: ', style: standard },
		TuiSegment{ text: 'ziggzagg.zig', style: standard_bold },
	])
	screen.print_text(x_off + 2, next_row + 3, right, height,
		'───────┼${'─'.repeat(max_int(width - 10, 0))}', color238, '')
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 4, right, sample_bottom, [
		TuiSegment{ text: '   1   │ ', style: color238 },
		TuiSegment{ text: 'const', style: color5 },
		TuiSegment{ text: ' std ', style: standard },
		TuiSegment{ text: '= @import', style: color5 },
		TuiSegment{ text: '(', style: standard },
		TuiSegment{ text: '"std"', style: color10 },
		TuiSegment{ text: ');', style: standard },
	])
	screen.print_text(x_off + 2, next_row + 5, right, height, '   2   │', color238, '')
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 6, right, sample_bottom, [
		TuiSegment{ text: '   3   │ ', style: color238 },
		TuiSegment{ text: 'pub ', style: color5 },
		TuiSegment{ text: 'fn ', style: color12 },
		TuiSegment{ text: 'main', style: color2 },
		TuiSegment{ text: '() ', style: standard },
		TuiSegment{ text: '!', style: color5 },
		TuiSegment{ text: 'void', style: color12 },
		TuiSegment{ text: ' {', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 7, right, sample_bottom, [
		TuiSegment{ text: '   4   │     ', style: color238 },
		TuiSegment{ text: 'const ', style: color5 },
		TuiSegment{ text: 'stdout ', style: standard },
		TuiSegment{ text: '=', style: color5 },
		TuiSegment{ text: ' std.Io.getStdOut().writer();', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 8, right, sample_bottom, [
		TuiSegment{ text: '   5   │     ', style: color238 },
		TuiSegment{ text: 'var ', style: color5 },
		TuiSegment{ text: 'i:', style: standard },
		TuiSegment{ text: ' usize', style: color12 },
		TuiSegment{ text: ' =', style: color5 },
		TuiSegment{ text: ' 1', style: color4 },
		TuiSegment{ text: ';', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 9, right, sample_bottom, [
		TuiSegment{ text: '   6   │     ', style: color238 },
		TuiSegment{ text: 'while ', style: color5 },
		TuiSegment{ text: '(i ', style: standard },
		TuiSegment{ text: '<= ', style: color5 },
		TuiSegment{ text: '16', style: color4 },
		TuiSegment{ text: ') : (i ', style: standard },
		TuiSegment{ text: '+= ', style: color5 },
		TuiSegment{ text: '1', style: color4 },
		TuiSegment{ text: ') {', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 10, right, sample_bottom, [
		TuiSegment{ text: '   7   │         ', style: color238 },
		TuiSegment{ text: 'if ', style: color5 },
		TuiSegment{ text: '(i ', style: standard },
		TuiSegment{ text: '% ', style: color5 },
		TuiSegment{ text: '15 ', style: color4 },
		TuiSegment{ text: '== ', style: color5 },
		TuiSegment{ text: '0', style: color4 },
		TuiSegment{ text: ') {', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 11, right, sample_bottom, [
		TuiSegment{ text: '   8   │             ', style: color238 },
		TuiSegment{ text: 'try ', style: color5 },
		TuiSegment{ text: 'stdout.writeAll(', style: standard },
		TuiSegment{ text: '"ZiggZagg', style: color10 },
		TuiSegment{ text: '\\n', style: color12 },
		TuiSegment{ text: '"', style: color10 },
		TuiSegment{ text: ');', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 12, right, sample_bottom, [
		TuiSegment{ text: '   9   │         ', style: color238 },
		TuiSegment{ text: '} ', style: standard },
		TuiSegment{ text: 'else if ', style: color5 },
		TuiSegment{ text: '(i ', style: standard },
		TuiSegment{ text: '% ', style: color5 },
		TuiSegment{ text: '3 ', style: color4 },
		TuiSegment{ text: '== ', style: color5 },
		TuiSegment{ text: '0', style: color4 },
		TuiSegment{ text: ') {', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 13, right, sample_bottom, [
		TuiSegment{ text: '  10   │             ', style: color238 },
		TuiSegment{ text: 'try ', style: color5 },
		TuiSegment{ text: 'stdout.writeAll(', style: standard },
		TuiSegment{ text: '"Zigg', style: color10 },
		TuiSegment{ text: '\\n', style: color12 },
		TuiSegment{ text: '"', style: color10 },
		TuiSegment{ text: ');', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 14, right, sample_bottom, [
		TuiSegment{ text: '  11   │         ', style: color238 },
		TuiSegment{ text: '} ', style: standard },
		TuiSegment{ text: 'else if ', style: color5 },
		TuiSegment{ text: '(i ', style: standard },
		TuiSegment{ text: '% ', style: color5 },
		TuiSegment{ text: '5 ', style: color4 },
		TuiSegment{ text: '== ', style: color5 },
		TuiSegment{ text: '0', style: color4 },
		TuiSegment{ text: ') {', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 15, right, sample_bottom, [
		TuiSegment{ text: '  12   │             ', style: color238 },
		TuiSegment{ text: 'try ', style: color5 },
		TuiSegment{ text: 'stdout.writeAll(', style: standard },
		TuiSegment{ text: '"Zagg', style: color10 },
		TuiSegment{ text: '\\n', style: color12 },
		TuiSegment{ text: '"', style: color10 },
		TuiSegment{ text: ');', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 16, right, sample_bottom, [
		TuiSegment{ text: '  13   │         ', style: color238 },
		TuiSegment{ text: '} ', style: standard },
		TuiSegment{ text: 'else ', style: color5 },
		TuiSegment{ text: '{', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 17, right, sample_bottom, [
		TuiSegment{ text: '  14   │             ', style: color238 },
		TuiSegment{ text: 'try ', style: color5 },
		TuiSegment{ text: 'stdout.print("{d}\\n", .{i})', style: standard_selection },
		TuiSegment{ text: ';', style: cursor },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 18, right, sample_bottom, [
		TuiSegment{ text: '  15   │         ', style: color238 },
		TuiSegment{ text: '}', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 19, right, sample_bottom, [
		TuiSegment{ text: '  16   │     ', style: color238 },
		TuiSegment{ text: '}', style: standard },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 20, right, sample_bottom, [
		TuiSegment{ text: '  17   │ ', style: color238 },
		TuiSegment{ text: '}', style: standard },
	])
	screen.print_text(x_off + 2, next_row + 21, right, height,
		'───────┴${'─'.repeat(max_int(width - 10, 0))}', color238, '')
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 22, right, sample_bottom, [
		TuiSegment{ text: 'witty ', style: color6 },
		TuiSegment{ text: 'on ', style: standard },
		TuiSegment{ text: ' main ', style: color4 },
		TuiSegment{ text: '[+] ', style: color1 },
		TuiSegment{ text: 'via ', style: standard },
		TuiSegment{ text: ' v0.13.0 ', style: color3 },
		TuiSegment{ text: 'via ', style: standard },
		TuiSegment{ text: '  impure (witty-env)', style: color4 },
	])
	screen.print_segments_wrapped(x_off, x_off + 2, next_row + 23, right, sample_bottom, [
		TuiSegment{ text: '✦ ', style: color4 },
		TuiSegment{ text: 'at ', style: standard },
		TuiSegment{ text: '10:36:15 ', style: color3 },
		TuiSegment{ text: '→', style: color2 },
	])
	next_row += 24
	if next_row < height {
		screen.fill_rect(x_off, next_row, width, height - next_row, TuiCell{
			style: standard
		})
	}

	words := lorem_ipsum.split_any(' \n')
	mut row := next_row + 1
	mut col := x_off + 2
	mut word_index := 0
	for row < height && words.len > 0 {
		word := words[word_index]
		word_index = (word_index + 1) % words.len
		word_width := word.len
		if col + word_width > right {
			row++
			col = x_off + 2
		}
		if row >= height {
			break
		}
		style := match word {
			'ipsum' {
				TuiStyle{
					fg: color_from_palette(config, 2)
					bg: bg
				}
			}
			'consectetur' {
				standard_bold
			}
			'reprehenderit' {
				standard_italic
			}
			'Praesent' {
				standard_bold_italic
			}
			'auctor' {
				standard_underline
			}
			'dui' {
				standard_double_underline
			}
			'erat' {
				standard_dashed_underline
			}
			'enim' {
				standard_dotted_underline
			}
			'odio' {
				standard_curly_underline
			}
			else {
				standard
			}
		}
		screen.print_text(col, row, right, height, word, style, '')
		col += word_width + 1
	}
}
