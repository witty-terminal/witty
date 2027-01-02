module cli

import configpkg
import os

fn preview_test_theme(name string) ThemeListElement {
	return ThemeListElement{
		theme: name
		path:  @FILE
	}
}

fn test_list_themes_tag_layouts_match_source() {
	assert sizeof(ColorScheme) == 1
	assert int(ColorScheme.all) == 0
	assert int(ColorScheme.dark) == 1
	assert int(ColorScheme.light) == 2

	assert sizeof(PreviewMode) == 1
	assert int(PreviewMode.normal) == 0
	assert int(PreviewMode.help) == 1
	assert int(PreviewMode.search) == 2
	assert int(PreviewMode.save) == 3
}

fn test_should_include_theme_dark_filter() {
	mut cfg := configpkg.Config.default_config()
	cfg.background = configpkg.ColorRGB{ r: 0x00, g: 0x00, b: 0x00 }
	assert should_include_theme(.dark, cfg) == true
	assert should_include_theme(.light, cfg) == false
	assert should_include_theme(.all, cfg) == true
}

fn test_should_include_theme_light_filter() {
	mut cfg := configpkg.Config.default_config()
	cfg.background = configpkg.ColorRGB{ r: 0xff, g: 0xff, b: 0xff }
	assert should_include_theme(.dark, cfg) == false
	assert should_include_theme(.light, cfg) == true
	assert should_include_theme(.all, cfg) == true
}

fn test_should_include_theme_midrange() {
	mut cfg := configpkg.Config.default_config()
	cfg.background = configpkg.ColorRGB{ r: 128, g: 128, b: 128 }
	assert should_include_theme(.light, cfg) == true
	assert should_include_theme(.dark, cfg) == false
}

fn test_should_include_theme_all() {
	mut cfg := configpkg.Config.default_config()
	cfg.background = configpkg.ColorRGB{ r: 0, g: 0, b: 0 }
	assert should_include_theme(.all, cfg) == true
	cfg.background = configpkg.ColorRGB{ r: 255, g: 255, b: 255 }
	assert should_include_theme(.all, cfg) == true
	cfg.background = configpkg.ColorRGB{ r: 100, g: 50, b: 200 }
	assert should_include_theme(.all, cfg) == true
}

fn test_theme_list_element_sorting() {
	mut themes := [
		ThemeListElement{ theme: 'Zenburn' },
		ThemeListElement{ theme: 'Dracula' },
		ThemeListElement{ theme: 'ayu' },
		ThemeListElement{ theme: 'Monokai' },
		ThemeListElement{ theme: 'gruvbox' },
	]
	themes.sort_with_compare(theme_list_less_than)
	assert themes[0].theme == 'ayu'
	assert themes[1].theme == 'Dracula'
	assert themes[2].theme == 'gruvbox'
	assert themes[3].theme == 'Monokai'
	assert themes[4].theme == 'Zenburn'
}

fn test_theme_list_element_to_uri() {
	theme := ThemeListElement{
		path:  '/home/user/.config/witty/themes/Dracula'
		theme: 'Dracula'
	}
	assert theme.to_uri() == 'file:///home/user/.config/witty/themes/Dracula'
	spaced := ThemeListElement{
		path: '/home/user/My Themes/Dracula'
	}.to_uri()
	assert spaced == 'file:///home/user/My%20Themes/Dracula'
}

fn test_preview_up() {
	mut p := Preview.init([], .all)!
	p.up(1)
	assert p.current == 0
	mut themes := []ThemeListElement{}
	for i in 0 .. 5 {
		themes << preview_test_theme('${i}')
	}
	p = Preview.init(themes, .all)!
	p.current = 3
	p.up(1)
	assert p.current == 2
	p.up(5)
	assert p.current == 0
}

fn test_preview_down() {
	mut p := Preview.init([], .all)!
	p.down(1)
	assert p.current == 0
	mut themes := []ThemeListElement{}
	for i in 0 .. 5 {
		themes << preview_test_theme('${i}')
	}
	p = Preview.init(themes, .all)!
	p.down(1)
	assert p.current == 1
	p.down(100)
	assert p.current == 4
}

fn test_preview_filter_cycling() {
	themes := [preview_test_theme('Test')]
	mut p := Preview.init(themes, .all)!
	assert p.theme_filter == .all
	p.theme_filter = .dark
	assert p.theme_filter == .dark
	p.theme_filter = .light
	assert p.theme_filter == .light
	p.theme_filter = .all
	assert p.theme_filter == .all
}

fn test_color_from_palette() {
	cfg := configpkg.Config.default_config()
	for index in [0, 1] {
		expected := cfg.palette.value[index]
		actual := color_from_palette(cfg, index)
		assert actual.eql(TuiRgb{ r: expected.r, g: expected.g, b: expected.b })
	}
}

fn test_options_defaults() {
	opts := Options{}
	assert opts.path == false
	assert opts.plain == false
	assert opts.color == .all
}

fn test_preview_public_lifecycle_and_styles() {
	mut preview := Preview.init([], .all)!
	assert preview.color_scheme == .light
	preview.color_scheme = .light
	assert preview.ui_fg().eql(TuiRgb{ r: 0, g: 0, b: 0 })
	assert preview.ui_bg().eql(TuiRgb{ r: 0xff, g: 0xff, b: 0xff })
	assert preview.ui_standard().fg == ?TuiRgb(preview.ui_fg())
	assert preview.ui_highlighted().bg == ?TuiRgb(preview.ui_hover_bg())
	assert preview.ui_selected().fg == ?TuiRgb(preview.ui_selected_fg())
	assert preview.ui_selected().bg == ?TuiRgb(preview.ui_selected_bg())
	assert preview.ui_err().fg == ?TuiRgb(preview.ui_err_fg())
	preview.deinit()
	assert preview.filtered.len == 0
	assert preview.text_input.get_text() == ''
}

fn test_parse_list_themes_options_uses_shared_cli_parser() {
	opts := parse_list_themes_options(['--path', '--plain=false', '--color=dark'])!
	assert opts.path
	assert !opts.plain
	assert opts.color == .dark

	if _ := parse_list_themes_options(['--unknown']) {
		assert false, 'unknown list-themes option must fail'
	}
}

fn test_preview_new_propagates_theme_load_failure() {
	missing := os.join_path(os.temp_dir(), 'witty-missing-theme-${os.getpid()}')
	os.rm(missing) or {}
	if _ := Preview.init([ThemeListElement{
		theme: 'Missing'
		path:  missing
	}], .all) {
		assert false, 'missing theme must fail preview initialization'
	}
}

fn test_preview_search_uses_text_input() {
	mut p := Preview.init([
		preview_test_theme('Dracula'),
		preview_test_theme('Gruvbox'),
	], .all)!
	p.mode = .search
	p.update(Event(KeyPressEvent{
		key: TuiKey{
			kind: .char_
			ch:   `d`
			text: 'd'
		}
	}))!
	assert p.text_input.get_text() == 'd'
	assert p.filtered.len == 1
	assert p.themes[p.filtered[0]].theme == 'Dracula'

	p.update(Event(KeyPressEvent{
		key: TuiKey{ kind: .backspace }
	}))!
	assert p.text_input.get_text() == ''
	assert p.filtered.len == 2
}

fn test_preview_ascii_lowercases_search_tokens_for_fuzzy() {
	mut p := Preview.init([
		preview_test_theme('Dracula'),
		preview_test_theme('ivory'),
	], .all)!
	p.text_input.insert_slice_at_cursor('D')
	p.update_filtered()!
	assert p.filtered.len == 1
	assert p.themes[p.filtered[0]].theme == 'Dracula'
	p.text_input.clear_retaining_capacity()
	p.text_input.insert_slice_at_cursor('d')
	p.update_filtered()!
	assert p.filtered.len == 1
	p.text_input.clear_retaining_capacity()
	p.text_input.insert_slice_at_cursor('İ')
	p.update_filtered()!
	assert p.filtered.len == 0
}

fn test_preview_terminal_colors_preserve_explicit_values_and_defaults() {
	fg := TuiRgb{ r: 1, g: 2, b: 3 }
	assert preview_terminal_color(none, fg).eql(fg)
	assert preview_terminal_color(configpkg.TerminalColorColor{
		color: configpkg.ColorRGB{ r: 7, g: 8, b: 9 }
	}, fg).eql(TuiRgb{ r: 7, g: 8, b: 9 })
}

fn test_clipboard_copy_sequence_uses_osc52() {
	assert clipboard_copy_sequence('hello') == '\x1b]52;c;aGVsbG8=\x07'
}
