module cli

import ascii
import configpkg
import fuzzy
import global_state
import net.urllib
import os
import term.ui as termui
import themepkg

const small_list_threshold = 10

// ColorScheme filters which themes to show by color scheme.
pub enum ColorScheme as u8 {
	all
	dark
	light
}

// Options are the command-line flags for list-themes.
pub struct Options {
pub mut:
	// If true, print the full path to the theme.
	path bool
	// If true, force a plain list of themes.
	plain bool
	// Specifies the color scheme of the themes to include in the list.
	color ColorScheme = .all
}

pub fn (opts Options) deinit() {
	_ = opts
}

pub fn (opts Options) help() ! {
	_ = opts
	action_options_help()!
}

// ThemeListElement represents a single discovered theme.
pub struct ThemeListElement {
pub mut:
	location themepkg.Location
	path     string
	theme    string
	rank     ?f64
}

fn theme_list_less_than(a &ThemeListElement, b &ThemeListElement) int {
	return ascii.order_ignore_case(a.theme, b.theme)
}

pub fn (self &ThemeListElement) to_uri() string {
	return urllib.URL{
		scheme: 'file'
		path:   self.path
	}.str()
}

pub type Event = KeyPressEvent | MouseEvent | ColorSchemeEvent | WinsizeEvent

pub struct KeyPressEvent {
pub:
	key TuiKey
}

pub struct MouseEvent {
pub:
	mouse TuiMouse
}

pub struct ColorSchemeEvent {
pub:
	scheme TuiColorScheme
}

pub struct WinsizeEvent {
pub:
	winsize TuiWinsize
}

enum PreviewMode as u8 {
	normal
	help
	search
	save
}

pub struct Preview {
mut:
	should_quit  bool
	themes       []ThemeListElement
	filtered     []uint
	current      uint
	window       uint
	hex          bool
	mode         PreviewMode    = .normal
	color_scheme TuiColorScheme = .light
	mouse        ?TuiMouse
	text_input   TuiTextInput
	ctx          &termui.Context = unsafe { nil }
	winsize      TuiWinsize
	theme_filter ColorScheme
}

pub fn Preview.init(themes []ThemeListElement, theme_filter ColorScheme) !Preview {
	mut p := Preview{
		themes:       themes
		theme_filter: theme_filter
		text_input:   TuiTextInput.new()
		winsize:      tui_terminal_size()
		color_scheme: .light
	}
	p.update_filtered()!
	return p
}

pub fn (mut self Preview) deinit() {
	self.filtered.clear()
	self.text_input.deinit()
}

fn (mut self Preview) update_filtered() ! {
	relative := if self.current > self.window { self.current - self.window } else { 0 }
	mut selected := ''
	if self.filtered.len > 0 && self.current < self.filtered.len {
		selected = self.themes[self.filtered[self.current]].theme
	}

	old_filtered := self.filtered.clone()
	self.filtered.clear()

	mut theme_config := configpkg.Config.default_config()

	search_text := self.text_input.get_text()
	if search_text.len > 0 {
		query := ascii.lower_string(search_text)
		tokens := query.split(' ').filter(it.len > 0)

		for i, mut theme in self.themes {
			theme_config.load_file(theme.path)!
			if !should_include_theme(self.theme_filter, theme_config) {
				continue
			}
			r := fuzzy.rank(theme.theme, tokens, fuzzy.RankOptions{
				to_lower: true
				plain:    true
			})
			if r != none {
				theme.rank = r
				self.filtered << uint(i)
			}
		}
	} else {
		for i, mut theme in self.themes {
			theme_config.load_file(theme.path)!
			if should_include_theme(self.theme_filter, theme_config) {
				self.filtered << uint(i)
				theme.rank = none
			}
		}
	}

	if old_filtered == self.filtered {
		return
	}

	if self.filtered.len == 0 {
		self.current = 0
		self.window = 0
		return
	}

	if selected.len > 0 {
		for idx, filt_idx in self.filtered {
			if self.themes[filt_idx].theme == selected {
				idx_usize := uint(idx)
				new_window := if idx_usize > relative { idx_usize - relative } else { uint(0) }
				self.current = idx_usize
				self.window = if self.filtered.len <= small_list_threshold {
					uint(0)
				} else {
					new_window
				}
				return
			}
		}
	}

	self.current = 0
	self.window = 0
}

fn (mut self Preview) up(count uint) {
	if self.filtered.len == 0 {
		self.current = 0
		return
	}
	self.current = if self.current > count { self.current - count } else { 0 }
}

fn (mut self Preview) down(count uint) {
	if self.filtered.len == 0 {
		self.current = 0
		return
	}
	self.current += count
	if self.current >= uint(self.filtered.len) {
		self.current = uint(self.filtered.len - 1)
	}
}

pub fn (mut self Preview) update(event Event) ! {
	match event {
		KeyPressEvent {
			key := event.key
			if key.is_char(`c`, true, false, false) {
				self.should_quit = true
				return
			}
			match self.mode {
				.normal {
					if key.is_char(`q`, false, false, false) || key.is_kind(.escape) {
						self.should_quit = true
					}
					if key.is_char(`?`, false, false, false) || key.is_kind(.f1)
						|| key.is_char(`h`, true, false, false) {
						self.mode = .help
					}
					if key.is_char(`/`, false, false, false) {
						self.mode = .search
					}
					if key.is_kind(.enter) && self.filtered.len > 0 {
						self.mode = .save
					}
					if key.is_char(`x`, true, false, false)
						|| key.is_char(`/`, true, false, false) {
						self.text_input.clear_retaining_capacity()
						self.update_filtered()!
					}
					if key.is_kind(.home) {
						self.current = 0
					}
					if key.is_kind(.end) && self.filtered.len > 0 {
						self.current = uint(self.filtered.len - 1)
					}
					if key.is_char(`j`, false, false, false)
						|| key.is_char(`+`, false, false, false) || key.is_kind(.down) {
						self.down(1)
					}
					if key.is_kind(.page_down) {
						self.down(20)
					}
					if key.is_char(`k`, false, false, false)
						|| key.is_char(`-`, false, false, false) || key.is_kind(.up) {
						self.up(1)
					}
					if key.is_kind(.page_up) {
						self.up(20)
					}
					if key.is_char(`h`, false, false, false)
						|| key.is_char(`x`, false, false, false) {
						self.hex = true
					}
					if key.is_char(`d`, false, false, false) {
						self.hex = false
					}
					if self.filtered.len > 0 {
						if key.is_char(`c`, false, false, false) {
							self.copy_to_system_clipboard(self.themes[self.filtered[self.current]].theme) or {}
						} else if key.is_char(`c`, false, true, false) {
							self.copy_to_system_clipboard(self.themes[self.filtered[self.current]].path) or {}
						}
					}
					if key.is_char(`f`, false, false, false) {
						match self.theme_filter {
							.all { self.theme_filter = .dark }
							.dark { self.theme_filter = .light }
							.light { self.theme_filter = .all }
						}
						self.update_filtered()!
					}
				}
				.help {
					if key.is_char(`q`, false, false, false) {
						self.should_quit = true
					}
					if key.is_char(`?`, false, false, false) || key.is_kind(.escape)
						|| key.is_kind(.f1) || key.is_char(`h`, true, false, false) {
						self.mode = .normal
					}
				}
				.search {
					if key.is_kind(.escape) || key.is_kind(.enter) {
						self.mode = .normal
						return
					}
					if key.is_char(`x`, true, false, false)
						|| key.is_char(`/`, true, false, false) {
						self.text_input.clear_retaining_capacity()
						self.update_filtered()!
						return
					}
					self.text_input.update(key)
					self.update_filtered()!
				}
				.save {
					if key.is_char(`q`, false, false, false) {
						self.should_quit = true
					}
					if key.is_kind(.escape) || key.is_kind(.enter) {
						self.mode = .normal
					}
					if key.is_char(`w`, false, false, false) {
						self.save_selected_theme()
					}
				}
			}
		}
		ColorSchemeEvent {
			self.color_scheme = event.scheme
		}
		MouseEvent {
			self.mouse = event.mouse
		}
		WinsizeEvent {
			self.winsize = event.winsize
		}
	}
}

fn (mut self Preview) copy_to_system_clipboard(text string) ! {
	if unsafe { self.ctx == nil } {
		return error('NoTty')
	}
	self.ctx.write(clipboard_copy_sequence(text))
	self.ctx.flush()
}

pub fn (self &Preview) ui_fg() TuiRgb {
	return match self.color_scheme {
		.light { TuiRgb{ r: 0x00, g: 0x00, b: 0x00 } }
		.dark { TuiRgb{ r: 0xff, g: 0xff, b: 0xff } }
	}
}

pub fn (self &Preview) ui_bg() TuiRgb {
	return match self.color_scheme {
		.light { TuiRgb{ r: 0xff, g: 0xff, b: 0xff } }
		.dark { TuiRgb{ r: 0x00, g: 0x00, b: 0x00 } }
	}
}

pub fn (self &Preview) ui_standard() TuiStyle {
	return TuiStyle{
		fg: self.ui_fg()
		bg: self.ui_bg()
	}
}

pub fn (self &Preview) ui_hover_bg() TuiRgb {
	return match self.color_scheme {
		.light { TuiRgb{ r: 0xbb, g: 0xbb, b: 0xbb } }
		.dark { TuiRgb{ r: 0x22, g: 0x22, b: 0x22 } }
	}
}

pub fn (self &Preview) ui_highlighted() TuiStyle {
	return TuiStyle{
		fg: self.ui_fg()
		bg: self.ui_hover_bg()
	}
}

pub fn (self &Preview) ui_selected_fg() TuiRgb {
	return TuiRgb{
		r: 0x00
		g: 0xaa
		b: 0x00
	}
}

pub fn (self &Preview) ui_selected_bg() TuiRgb {
	return match self.color_scheme {
		.light { TuiRgb{ r: 0xaa, g: 0xaa, b: 0xaa } }
		.dark { TuiRgb{ r: 0x33, g: 0x33, b: 0x33 } }
	}
}

pub fn (self &Preview) ui_selected() TuiStyle {
	return TuiStyle{
		fg: self.ui_selected_fg()
		bg: self.ui_selected_bg()
	}
}

pub fn (self &Preview) ui_err_fg() TuiRgb {
	return TuiRgb{
		r: 0xff
		g: 0x00
		b: 0x00
	}
}

pub fn (self &Preview) ui_err() TuiStyle {
	return TuiStyle{
		fg: self.ui_err_fg()
		bg: self.ui_bg()
	}
}

struct PreviewApp {
mut:
	preview Preview
	screen  TuiScreen
	dirty   bool = true
}

fn preview_frame_cb(userdata voidptr) {
	mut app := unsafe { &PreviewApp(userdata) }
	if app.preview.should_quit {
		if unsafe { app.preview.ctx != nil } {
			app.preview.ctx.show_cursor()
			app.preview.ctx.reset()
			app.preview.ctx.flush()
		}
		exit(0)
	}
	ws := TuiWinsize{
		cols: u16(if app.preview.ctx.window_width > 0 {
			app.preview.ctx.window_width
		} else {
			int(app.preview.winsize.cols)
		})
		rows: u16(if app.preview.ctx.window_height > 0 {
			app.preview.ctx.window_height
		} else {
			int(app.preview.winsize.rows)
		})
	}
	if ws.cols != app.screen.width || ws.rows != app.screen.height {
		app.screen.resize(ws)
		app.preview.winsize = ws
		app.dirty = true
	}
	if app.dirty {
		app.preview.draw_screen(mut app.screen) or {}
		app.screen.render(mut app.preview.ctx)
		app.dirty = false
	}
}

fn preview_event_cb(ev &termui.Event, userdata voidptr) {
	mut app := unsafe { &PreviewApp(userdata) }
	match ev.typ {
		.key_down {
			key := TuiKey.from_term_event(ev)
			app.preview.update(Event(KeyPressEvent{
				key: key
			})) or {}
			app.dirty = true
		}
		.mouse_down, .mouse_up, .mouse_move, .mouse_drag, .mouse_scroll {
			if mouse := TuiMouse.from_term_event(ev) {
				app.preview.update(Event(MouseEvent{
					mouse: mouse
				})) or {}
				app.dirty = true
			}
		}
		.resized {
			ws := TuiWinsize{
				cols: u16(if ev.width > 0 { ev.width } else { 80 })
				rows: u16(if ev.height > 0 { ev.height } else { 24 })
			}
			app.preview.update(Event(WinsizeEvent{
				winsize: ws
			})) or {}
			app.screen.resize(ws)
			app.dirty = true
		}
		else {}
	}
	if app.preview.should_quit {
		if unsafe { app.preview.ctx != nil } {
			app.preview.ctx.show_cursor()
			app.preview.ctx.reset()
			app.preview.ctx.flush()
		}
		exit(0)
	}
}

pub fn (mut self Preview) run() ! {
	mut app := &PreviewApp{
		preview: self
		screen:  TuiScreen.new(self.winsize)
		dirty:   true
	}
	mut ctx := termui.init(
		user_data:            app
		frame_fn:             preview_frame_cb
		event_fn:             preview_event_cb
		window_title:         'Witty Theme Preview'
		frame_rate:           30
		hide_cursor:          true
		mouse_enabled:        true
		use_alternate_buffer: true
		capture_events:       true
	)
	app.preview.ctx = ctx
	ctx.run()!
}

fn preview_terminal_color(value ?configpkg.TerminalColor, fallback TuiRgb) TuiRgb {
	color := value or { return fallback }
	return match color {
		configpkg.TerminalColorColor {
			TuiRgb{
				r: color.color.r
				g: color.color.g
				b: color.color.b
			}
		}
		configpkg.TerminalColorCellForeground, configpkg.TerminalColorCellBackground {
			panic('theme preview requires an explicit terminal color')
		}
	}
}

fn preview_palette_style(config configpkg.Config, index int, bg TuiRgb) TuiStyle {
	return TuiStyle{
		fg: color_from_palette(config, index)
		bg: bg
	}
}

fn min_int(a int, b int) int {
	return if a < b { a } else { b }
}

fn max_int(a int, b int) int {
	return if a > b { a } else { b }
}

fn (mut self Preview) save_selected_theme() {
	if self.filtered.len == 0 {
		return
	}
	idx := self.filtered[self.current]
	theme := self.themes[idx]
	write_auto_theme_file(theme.theme) or { return }
}

const lorem_ipsum = $embed_file('lorem_ipsum.txt').to_string()

fn resolve_auto_theme_path() !string {
	main_cfg_path := configpkg.preferred_default_file_path()!
	if main_cfg_path.len == 0 {
		return error('no default config path')
	}
	base_dir := os.dir(main_cfg_path)
	return os.join_path(base_dir, 'auto', 'theme.witty')
}

fn write_auto_theme_file(theme_name string) ! {
	auto_path := resolve_auto_theme_path()!
	dir := os.dir(auto_path)
	if dir.len > 0 {
		os.mkdir_all(dir)!
	}
	os.write_file(auto_path, 'theme = ${theme_name}\n')!
}

fn color_from_palette(cfg configpkg.Config, palette int) TuiRgb {
	c := cfg.palette.value[palette]
	return TuiRgb{
		r: c.r
		g: c.g
		b: c.b
	}
}

fn preview(themes []ThemeListElement, theme_filter ColorScheme) ! {
	mut app := Preview.init(themes, theme_filter)!
	defer {
		app.deinit()
	}
	app.run()!
}

pub fn should_include_theme(theme_filter ColorScheme, theme_config configpkg.Config) bool {
	rf := f32(theme_config.background.r) / 255.0
	gf := f32(theme_config.background.g) / 255.0
	bf := f32(theme_config.background.b) / 255.0
	luminance := 0.2126 * rf + 0.7152 * gf + 0.0722 * bf
	is_dark := luminance < 0.5
	return theme_filter == .all || (theme_filter == .dark && is_dark)
		|| (theme_filter == .light && !is_dark)
}

pub fn run_list_themes(args []string) !int {
	opts := parse_list_themes_options(args)!

	resources_dir := global_state.get_state().resources_dir.app()
	if resources_dir == none {
		eprintln('Could not find the Witty resources directory. Please ensure that Witty is installed correctly.')
	}

	mut count := 0
	mut themes := []ThemeListElement{}

	mut it := themepkg.LocationIterator.new()
	for {
		loc := it.next() or { break }
		if !os.exists(loc.dir) {
			continue
		}
		entries := os.ls(loc.dir) or {
			eprintln('error trying to open ${loc.dir}: ${err}')
			continue
		}
		for entry in entries {
			full_path := os.join_path(loc.dir, entry)
			if !os.is_file(full_path) && !os.is_link(full_path) {
				continue
			}
			if entry == '.DS_Store' {
				continue
			}
			count += 1
			themes << ThemeListElement{
				path:     full_path
				location: loc.location
				theme:    entry
			}
		}
	}

	if count == 0 {
		eprintln('No themes found, check to make sure that the themes were installed correctly.')
		return 1
	}

	themes.sort_with_compare(theme_list_less_than)

	if can_pretty_print && !opts.plain && os.is_atty(1) > 0 {
		preview(themes, opts.color)!
		return 0
	}

	mut theme_config := configpkg.Config.default_config()
	for theme in themes {
		theme_config.load_file(theme.path)!
		if !should_include_theme(opts.color, theme_config) {
			continue
		}
		if opts.path {
			println('${theme.theme} (${theme.location}) ${theme.path}')
		} else {
			println('${theme.theme} (${theme.location})')
		}
	}

	return 0
}

fn parse_list_themes_options(args []string) !Options {
	return parse_action_options[Options](args)
}
