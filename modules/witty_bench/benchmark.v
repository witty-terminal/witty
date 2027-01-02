module witty_bench

import cli_args
import os
import osc
import simd
import terminal
import unicode

#flag -I @VMODROOT/modules/witty_bench

#include "benchmark_shims.h"

fn C.witty_benchmark_wcwidth(cp u32) int

fn C.witty_benchmark_do_not_optimize_u64(value u64)

fn C.witty_benchmark_do_not_optimize_ptr(value voidptr)

// This module translates src/benchmark from Ghostty commit
// 6c0e02d1138d5376e4ac2f5e311b225494514a97. The reusable Benchmark control
// layer is in benchmark_core.v. The C API uses its once mode; the action bodies
// below retain their setup, one step, and teardown in that order.

pub enum Action as u8 {
	codepoint_width
	grapheme_break
	screen_clone
	terminal_parser
	terminal_stream
	is_symbol
	osc_parser
}

pub enum CodepointWidthMode as u8 {
	noop
	wcwidth
	simd
	table
}

pub struct CodepointWidthOptions {
pub mut:
	mode CodepointWidthMode
	data ?string
}

pub enum GraphemeBreakMode as u8 {
	noop
	table
}

pub struct GraphemeBreakOptions {
pub mut:
	mode GraphemeBreakMode = .table
	data ?string
}

pub enum IsSymbolMode as u8 {
	uucode
	table
}

pub struct IsSymbolOptions {
pub mut:
	mode IsSymbolMode
	data ?string
}

pub enum ScreenCloneMode as u8 {
	noop
	clone
	render
}

pub struct ScreenCloneOptions {
pub mut:
	mode          ScreenCloneMode = .clone
	terminal_rows u16             = 80
	terminal_cols u16             = 120
	data          ?string
}

pub enum TerminalStreamMode as u8 {
	hot
	cold
}

pub struct TerminalStreamOptions {
pub mut:
	mode                 TerminalStreamMode = .hot
	terminal_rows        u16                = 80
	terminal_cols        u16                = 120
	max_scrollback       uint               = 10_000
	max_scrollback_lines uint
	data                 ?string
}

pub fn (self TerminalStreamOptions) help_text() string {
	return [
		'Usage: witty-bench +terminal-stream [OPTIONS]',
		'',
		'Options:',
		'  --mode=<hot|cold>                 Scrollback tier mode (default: hot)',
		'  --terminal-rows=<n>               Terminal height in rows (default: 80)',
		'  --terminal-cols=<n>               Terminal width in columns (default: 120)',
		'  --max-scrollback=<bytes>          Max scrollback memory (e.g. 0, 100000, 10M, 100M)',
		'  --max-scrollback <bytes>          Space-separated alias for --max-scrollback=<bytes>',
		'  --max-scrollback-lines=<n>        Max scrollback line budget (default: 0, unlimited)',
		'  --data=<path>                     Input VT stream file path (or - for stdin)',
		'  -h, --help                        Show this help and exit',
	].join('\n')
}

pub fn (mut self TerminalStreamOptions) help() ! {
	println(self.help_text())
}

pub struct TerminalParserOptions {
pub mut:
	data ?string
}

pub struct OscParserOptions {
pub mut:
	data ?string
}

// DataFile preserves the source's optional file result in a V value. `present`
// distinguishes no configured input from stdin, whose descriptor is zero.
pub struct DataFile {
mut:
	file    os.File
	present bool
}

// data_file returns no handle for none, stdin for "-", or an owned file for
// every other path, matching benchmark/options.zig dataFile.
pub fn data_file(path ?string) !DataFile {
	value := path or { return DataFile{} }
	if value == '-' {
		return DataFile{
			file:    os.stdin()
			present: true
		}
	}
	return DataFile{
		file:    os.open(value)!
		present: true
	}
}

pub fn (mut self DataFile) close() {
	if self.present {
		self.file.close()
	}
	self.present = false
}

pub fn (mut self DataFile) read(mut buf []u8) !int {
	if !self.present {
		return 0
	}
	return self.file.read(mut buf) or {
		if self.file.eof() {
			return 0
		}
		return err
	}
}

// parse_argument_string retains the benchmark module's public helper while the
// shared CLI translation owns the iterator implementation used here and by the
// synthetic generator CLI.
pub fn parse_argument_string(input string) []string {
	return cli_args.parse_argument_string(input)
}

pub fn parse_action(name string) ?Action {
	return match name {
		'codepoint-width' { .codepoint_width }
		'grapheme-break' { .grapheme_break }
		'screen-clone' { .screen_clone }
		'terminal-parser' { .terminal_parser }
		'terminal-stream' { .terminal_stream }
		'is-symbol' { .is_symbol }
		'osc-parser' { .osc_parser }
		else { none }
	}
}

// Args translates benchmark.cli.Args exactly: either read the current process
// arguments or parse one general argument string.
pub struct CliArgs {}

pub struct StringArgs {
pub:
	value string
}

pub type Args = CliArgs | StringArgs

// src/main_bench.zig and benchmark/cli.zig: detect one +action before
// dispatching the existing options/implementation/once-mode lifecycle.
pub fn main() ! {
	for argument in os.args[1..] {
		if argument.starts_with('+') {
			break
		}
		if argument == '--help' || argument == '-h' {
			println('Usage: witty-bench +<action> [OPTIONS]')
			println('Actions: +codepoint-width, +grapheme-break, +screen-clone, +terminal-parser, +terminal-stream, +is-symbol, +osc-parser')
			println('Run witty-bench +terminal-stream --help for stream options (--max-scrollback, etc.).')
			return
		}
	}
	mut selected := ?Action(none)
	for argument in os.args {
		if !argument.starts_with('+') {
			continue
		}
		if _ := selected { return error('MultipleActions') }
		selected = parse_action(argument[1..]) or {
			return error('InvalidAction')
		}
	}
	action := selected or { return error('NoAction') }
	main_action(action, CliArgs{})!
}

// run_cli parses the action options, constructs its implementation, and runs
// it once, matching benchmark.cli.mainAction as invoked by CApi.zig.
pub fn run_cli(action_name string, argument_string string) ! {
	action := parse_action(action_name) or { return error('unknown action=${action_name}') }
	main_action(action, StringArgs{
		value: argument_string
	})!
}

// main_action parses action-specific options, constructs the corresponding
// implementation, and runs its benchmark once. Mirrors benchmark.cli.mainAction.
pub fn main_action(action Action, args_source Args) ! {
	args := match args_source {
		CliArgs {
			mut iter := cli_args.args_iterator()
			defer {
				iter.deinit()
			}
			mut values := []string{}
			for {
				values << (iter.next() or { break })
			}
			values
		}
		StringArgs {
			parse_argument_string(args_source.value)
		}
	}

	match action {
		.codepoint_width { run_codepoint_width(args)! }
		.grapheme_break { run_grapheme_break(args)! }
		.screen_clone { run_screen_clone(args)! }
		.terminal_parser { run_terminal_parser(args)! }
		.terminal_stream { run_terminal_stream(args)! }
		.is_symbol { run_is_symbol(args)! }
		.osc_parser { run_osc_parser(args)! }
	}
}

@[heap]
pub struct CodepointWidth {
pub:
	opts CodepointWidthOptions
mut:
	data DataFile
}

pub fn CodepointWidth.create(opts CodepointWidthOptions) &CodepointWidth {
	return &CodepointWidth{
		opts: opts
	}
}

pub fn (mut self CodepointWidth) destroy() {
	self.data.close()
}

pub fn (mut self CodepointWidth) benchmark() Benchmark {
	step_fn := match self.opts.mode {
		.noop { codepoint_width_step_noop }
		.wcwidth { codepoint_width_step_wcwidth }
		.simd { codepoint_width_step_simd }
		.table { codepoint_width_step_table }
	}

	return Benchmark.init(voidptr(self), VTable{
		step_fn:     step_fn
		setup_fn:    codepoint_width_setup
		teardown_fn: codepoint_width_teardown
	})
}

fn run_codepoint_width(args []string) ! {
	mut opts := CodepointWidthOptions{}
	cli_args.parse(mut opts, args)!
	mut implementation := CodepointWidth.create(opts)
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn codepoint_width_setup(ptr voidptr) ! {
	mut self := unsafe { &CodepointWidth(ptr) }
	assert !self.data.present
	self.data = data_file(self.opts.data)!
}

fn codepoint_width_teardown(ptr voidptr) {
	mut self := unsafe { &CodepointWidth(ptr) }
	self.data.close()
}

fn codepoint_width_step_noop(ptr voidptr) ! {
	_ = ptr
}

fn codepoint_width_step_wcwidth(ptr voidptr) ! {
	$if windows {
		_ = ptr
		return error('wcwidth is unavailable on Windows')
	} $else {
		mut self := unsafe { &CodepointWidth(ptr) }
		if !self.data.present {
			return
		}

		mut decoder := terminal.UTF8Decoder{}
		mut buf := []u8{len: 4096}
		for {
			n := self.data.read(mut buf)!
			if n == 0 {
				break
			}
			for c in buf[..n] {
				result := decoder.next(c)
				assert result.consumed
				if cp := result.codepoint {
					C.witty_benchmark_do_not_optimize_u64(u64(C.witty_benchmark_wcwidth(cp)))
				}
			}
		}
	}
}

fn codepoint_width_step_table(ptr voidptr) ! {
	mut self := unsafe { &CodepointWidth(ptr) }
	if !self.data.present {
		return
	}

	mut decoder := terminal.UTF8Decoder{}
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			break
		}
		for c in buf[..n] {
			result := decoder.next(c)
			assert result.consumed
			if cp := result.codepoint {
				value := if cp <= 0xff { u8(1) } else { unicode.get(cp).width() }
				C.witty_benchmark_do_not_optimize_u64(u64(value))
			}
		}
	}
}

fn codepoint_width_step_simd(ptr voidptr) ! {
	mut self := unsafe { &CodepointWidth(ptr) }
	if !self.data.present {
		return
	}

	mut decoder := terminal.UTF8Decoder{}
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			break
		}
		for c in buf[..n] {
			result := decoder.next(c)
			assert result.consumed
			if cp := result.codepoint {
				C.witty_benchmark_do_not_optimize_u64(u64(simd.codepoint_width(cp)))
			}
		}
	}
}

@[heap]
pub struct GraphemeBreak {
pub:
	opts GraphemeBreakOptions
mut:
	data DataFile
}

pub fn GraphemeBreak.create(opts GraphemeBreakOptions) &GraphemeBreak {
	return &GraphemeBreak{
		opts: opts
	}
}

pub fn (mut self GraphemeBreak) destroy() {
	self.data.close()
}

pub fn (mut self GraphemeBreak) benchmark() Benchmark {
	step_fn := match self.opts.mode {
		.noop { grapheme_break_step_noop }
		.table { grapheme_break_step_table }
	}

	return Benchmark.init(voidptr(self), VTable{
		step_fn:     step_fn
		setup_fn:    grapheme_break_setup
		teardown_fn: grapheme_break_teardown
	})
}

fn run_grapheme_break(args []string) ! {
	mut opts := GraphemeBreakOptions{}
	cli_args.parse(mut opts, args)!
	mut implementation := GraphemeBreak.create(opts)
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn grapheme_break_setup(ptr voidptr) ! {
	mut self := unsafe { &GraphemeBreak(ptr) }
	assert !self.data.present
	self.data = data_file(self.opts.data)!
}

fn grapheme_break_teardown(ptr voidptr) {
	mut self := unsafe { &GraphemeBreak(ptr) }
	self.data.close()
}

fn grapheme_break_step_noop(ptr voidptr) ! {
	mut self := unsafe { &GraphemeBreak(ptr) }
	if !self.data.present {
		return
	}
	mut decoder := terminal.UTF8Decoder{}
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			return
		}
		for c in buf[..n] {
			decoder.next(c)
		}
	}
}

fn grapheme_break_step_table(ptr voidptr) ! {
	mut self := unsafe { &GraphemeBreak(ptr) }
	if !self.data.present {
		return
	}

	mut decoder := terminal.UTF8Decoder{}
	mut state := unicode.BreakState.default
	mut cp1 := u32(0)
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			break
		}
		for c in buf[..n] {
			result := decoder.next(c)
			assert result.consumed
			if cp2 := result.codepoint {
				is_break := unicode.grapheme_break(cp1, cp2, &state)
				C.witty_benchmark_do_not_optimize_u64(u64(is_break))
				cp1 = cp2
			}
		}
	}
}

@[heap]
pub struct IsSymbol {
pub:
	opts IsSymbolOptions
mut:
	data DataFile
}

pub fn IsSymbol.create(opts IsSymbolOptions) &IsSymbol {
	return &IsSymbol{
		opts: opts
	}
}

pub fn (mut self IsSymbol) destroy() {
	self.data.close()
}

pub fn (mut self IsSymbol) benchmark() Benchmark {
	step_fn := match self.opts.mode {
		.uucode { is_symbol_step_uucode }
		.table { is_symbol_step_table }
	}

	return Benchmark.init(voidptr(self), VTable{
		step_fn:     step_fn
		setup_fn:    is_symbol_setup
		teardown_fn: is_symbol_teardown
	})
}

fn run_is_symbol(args []string) ! {
	mut opts := IsSymbolOptions{}
	cli_args.parse(mut opts, args)!
	mut implementation := IsSymbol.create(opts)
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn is_symbol_setup(ptr voidptr) ! {
	mut self := unsafe { &IsSymbol(ptr) }
	assert !self.data.present
	self.data = data_file(self.opts.data)!
}

fn is_symbol_teardown(ptr voidptr) {
	mut self := unsafe { &IsSymbol(ptr) }
	self.data.close()
}

fn is_symbol_step_uucode(ptr voidptr) ! {
	mut self := unsafe { &IsSymbol(ptr) }
	if !self.data.present {
		return
	}

	mut decoder := terminal.UTF8Decoder{}
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			break
		}
		for c in buf[..n] {
			result := decoder.next(c)
			assert result.consumed
			if cp := result.codepoint {
				C.witty_benchmark_do_not_optimize_u64(u64(unicode.is_symbol_uucode(cp)))
			}
		}
	}
}

fn is_symbol_step_table(ptr voidptr) ! {
	mut self := unsafe { &IsSymbol(ptr) }
	if !self.data.present {
		return
	}

	mut decoder := terminal.UTF8Decoder{}
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			break
		}
		for c in buf[..n] {
			result := decoder.next(c)
			assert result.consumed
			if cp := result.codepoint {
				C.witty_benchmark_do_not_optimize_u64(u64(unicode.is_symbol(cp)))
			}
		}
	}
}

@[heap]
pub struct TerminalParser {
pub:
	opts TerminalParserOptions
mut:
	data DataFile
}

pub fn TerminalParser.create(opts TerminalParserOptions) &TerminalParser {
	return &TerminalParser{
		opts: opts
	}
}

pub fn (mut self TerminalParser) destroy() {
	self.data.close()
}

pub fn (mut self TerminalParser) benchmark() Benchmark {
	return Benchmark.init(voidptr(self), VTable{
		step_fn:     terminal_parser_step
		setup_fn:    terminal_parser_setup
		teardown_fn: terminal_parser_teardown
	})
}

fn run_terminal_parser(args []string) ! {
	mut opts := TerminalParserOptions{}
	cli_args.parse(mut opts, args)!
	mut implementation := TerminalParser.create(opts)
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn terminal_parser_setup(ptr voidptr) ! {
	mut self := unsafe { &TerminalParser(ptr) }
	assert !self.data.present
	self.data = data_file(self.opts.data)!
}

fn terminal_parser_teardown(ptr voidptr) {
	mut self := unsafe { &TerminalParser(ptr) }
	self.data.close()
}

fn terminal_parser_step(ptr voidptr) ! {
	mut self := unsafe { &TerminalParser(ptr) }
	if !self.data.present {
		return
	}

	mut parser := terminal.Parser{}
	defer {
		parser.deinit()
	}
	mut buf := []u8{len: 4096}
	for {
		n := self.data.read(mut buf)!
		if n == 0 {
			break
		}
		for c in buf[..n] {
			actions := parser.next(c)
			C.witty_benchmark_do_not_optimize_ptr(&actions)
		}
	}
}

@[heap]
pub struct TerminalStream {
pub:
	opts TerminalStreamOptions
pub mut:
	terminal terminal.Terminal
	stream   terminal.Stream[TerminalStreamHandler]
mut:
	data     DataFile
	read_buf []u8
}

// parse_scrollback_bytes parses unsigned scrollback byte limits, supporting
// plain integers (0, 100000, 1000000) and size suffixes (K, KB, KiB, M, MB, MiB, G, GB, GiB).
pub fn parse_scrollback_bytes(raw string) !uint {
	trimmed := raw.trim_space().replace('_', '')
	if trimmed.len == 0 {
		return error('invalid value')
	}
	mut split := 0
	for split < trimmed.len && trimmed[split] >= `0` && trimmed[split] <= `9` {
		split++
	}
	if split == 0 {
		return error('invalid value')
	}
	num_str := trimmed[..split]
	suffix := trimmed[split..].to_lower()
	mult := match suffix {
		'' { u64(1) }
		'k', 'kib' { u64(1024) }
		'kb' { u64(1000) }
		'm', 'mib' { u64(1024 * 1024) }
		'mb' { u64(1000 * 1000) }
		'g', 'gib' { u64(1024 * 1024 * 1024) }
		'gb' { u64(1000 * 1000 * 1000) }
		else { return error('invalid value') }
	}
	mut base := u64(0)
	max_uint := u64(~uint(0))
	for ch in num_str.bytes() {
		digit := u64(ch - `0`)
		if base > (max_uint - digit) / 10 {
			return error('max-scrollback overflow')
		}
		base = base * 10 + digit
	}
	if base > max_uint / mult {
		return error('max-scrollback overflow')
	}
	return uint(base * mult)
}

// normalize_terminal_stream_args normalizes space-separated flags and human
// byte suffixes for +terminal-stream before invoking cli_args.parse.
pub fn normalize_terminal_stream_args(args []string) !([]string, bool) {
	mut normalized := []string{cap: args.len}
	mut i := 0
	for i < args.len {
		arg := args[i]
		if arg == '--help' || arg == '-h' {
			return normalized, true
		}
		if arg == '+terminal-stream' {
			i++
			continue
		}
		if arg.starts_with('--max-scrollback=') {
			val := arg['--max-scrollback='.len..]
			bytes := parse_scrollback_bytes(val)!
			normalized << '--max-scrollback=${bytes}'
			i++
			continue
		}
		if arg == '--max-scrollback' {
			if i + 1 >= args.len {
				return error('value required')
			}
			bytes := parse_scrollback_bytes(args[i + 1])!
			normalized << '--max-scrollback=${bytes}'
			i += 2
			continue
		}
		if arg in ['--mode', '--terminal-rows', '--terminal-cols', '--max-scrollback-lines', '--data'] {
			if i + 1 >= args.len {
				return error('value required')
			}
			normalized << '${arg}=${args[i + 1]}'
			i += 2
			continue
		}
		normalized << arg
		i++
	}
	return normalized, false
}

// Create a TerminalStream benchmark instance with hot or cold scrollback limits.
pub fn TerminalStream.create(opts TerminalStreamOptions) !&TerminalStream {
	mut eff_scrollback := opts.max_scrollback
	mut eff_lines := opts.max_scrollback_lines
	if opts.mode == .cold {
		if eff_scrollback <= 10_000 {
			eff_scrollback = 64_000_000
		}
		if eff_lines == 0 {
			eff_lines = 1_000_000
		}
	}
	mut ptr := &TerminalStream{
		opts:     opts
		terminal: terminal.Terminal.init(terminal.Options{
			rows:                 opts.terminal_rows
			cols:                 opts.terminal_cols
			max_scrollback:       eff_scrollback
			max_scrollback_lines: eff_lines
		})!
		read_buf: []u8{len: 65536}
	}
	// The source's stream holds a pointer to the handler stored beside it;
	// the V stream stores the handler value, which holds the same pointer.
	ptr.stream = terminal.Stream.init[TerminalStreamHandler](TerminalStreamHandler{
		t:        &ptr.terminal
		readonly: terminal.ReadonlyHandler{
			terminal: &ptr.terminal
		}
	})
	return ptr
}

pub fn (mut self TerminalStream) destroy() {
	self.data.close()
	self.stream.deinit()
	self.terminal.deinit()
}

pub fn (mut self TerminalStream) benchmark() Benchmark {
	return Benchmark.init(voidptr(self), VTable{
		step_fn:     terminal_stream_step
		setup_fn:    terminal_stream_setup
		teardown_fn: terminal_stream_teardown
	})
}

fn run_terminal_stream(args []string) ! {
	mut opts := TerminalStreamOptions{}
	normalized, help_requested := normalize_terminal_stream_args(args)!
	if help_requested {
		opts.help()!
		return
	}
	cli_args.parse(mut opts, normalized)!
	mut implementation := TerminalStream.create(opts)!
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn terminal_stream_setup(ptr voidptr) ! {
	mut self := unsafe { &TerminalStream(ptr) }
	self.terminal.full_reset()
	assert !self.data.present
	self.data = data_file(self.opts.data)!
}

fn terminal_stream_teardown(ptr voidptr) {
	mut self := unsafe { &TerminalStream(ptr) }
	self.data.close()
}

fn terminal_stream_step(ptr voidptr) ! {
	mut self := unsafe { &TerminalStream(ptr) }
	if !self.data.present {
		return
	}

	if self.read_buf.len < 65536 {
		self.read_buf = []u8{len: 65536}
	}
	for {
		n := self.data.read(mut self.read_buf)!
		if n == 0 {
			break
		}
		self.stream.next_slice(self.read_buf[..n]) or {
			// error processing data file chunk
			return error('BenchmarkFailed')
		}
	}
}

// TerminalStreamHandler dispatches VT stream actions against the target terminal
// so +terminal-stream exercises realistic terminal workloads.
pub struct TerminalStreamHandler {
pub mut:
	t        &terminal.Terminal = unsafe { nil }
	readonly terminal.ReadonlyHandler
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_print(value terminal.ActionPrint) ! {
	self.t.print(value.cp)!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_print_run(run []u32) ! {
	self.t.print_ascii_run(run)!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_print_ascii_bytes(run []u8) ! {
	self.t.print_ascii_bytes(run)!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_linefeed() ! {
	self.t.linefeed()!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_carriage_return() {
	self.t.carriage_return()
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_backspace() {
	self.t.backspace()
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_horizontal_tab(count u16) {
	if self.readonly.terminal == unsafe { nil } && self.t != unsafe { nil } {
		self.readonly.terminal = self.t
	}
	self.readonly.vt_horizontal_tab(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_up(value u16) {
	self.t.cursor_up(value)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_down(value u16) {
	self.t.cursor_down(value)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_left(value u16) {
	self.t.cursor_left(value)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_right(value u16) {
	self.t.cursor_right(value)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_pos(row u16, col u16) {
	self.t.set_cursor_pos(row, col)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_col(col u16) {
	self.t.set_cursor_pos(uint(self.t.screens.active.cursor.y) + 1, col)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_cursor_row(row u16) {
	self.t.set_cursor_pos(row, uint(self.t.screens.active.cursor.x) + 1)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_erase_line(mode terminal.EraseLine, protected bool) {
	self.t.erase_line(mode, protected)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_erase_display(mode terminal.EraseDisplay, protected bool) ! {
	self.t.erase_display(mode, protected)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_scroll_up(count uint) ! {
	self.t.scroll_up(count)!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_scroll_down(count uint) ! {
	self.t.scroll_down(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_erase_chars(count uint) {
	self.t.erase_chars(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_delete_chars(count uint) {
	self.t.delete_chars(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_insert_lines(count uint) {
	self.t.insert_lines(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_delete_lines(count uint) {
	self.t.delete_lines(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_insert_blanks(count uint) {
	self.t.insert_blanks(count)
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_index() ! {
	self.t.index()!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_reverse_index() ! {
	self.t.reverse_index()
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_next_line() ! {
	self.t.index()!
	self.t.carriage_return()
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_apc_start() {}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_apc_put(byte_val u8) {
	_ = byte_val
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_apc_put_slice(bytes []u8) {
	_ = bytes
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_apc_end() ! {}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_dcs_put(byte_val u8) ! {
	_ = byte_val
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_dcs_put_slice(bytes []u8) ! {
	_ = bytes
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_start_hyperlink(uri string, id string) ! {
	id_opt := if id == '' { ?string(none) } else { ?string(id) }
	self.t.screens.active.start_hyperlink(uri, id_opt)!
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_end_hyperlink() ! {
	self.t.screens.active.end_hyperlink()
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_window_title(title string) ! {
	_ = title
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_report_pwd(url string) ! {
	_ = url
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_set_attribute(attr terminal.SgrAttribute) ! {
	match attr {
		terminal.SgrUnknown {}
		else {
			self.t.set_attribute(attr) or {}
		}
	}
}

@[inline]
pub fn (mut self TerminalStreamHandler) vt_set_attributes(attrs []terminal.SgrAttribute) ! {
	if self.readonly.terminal == unsafe { nil } && self.t != unsafe { nil } {
		self.readonly.terminal = self.t
	}
	self.readonly.vt_set_attributes(attrs)!
}

pub fn (mut self TerminalStreamHandler) vt(action terminal.ActionKey, value terminal.ActionValue) ! {
	if self.readonly.terminal == unsafe { nil } && self.t != unsafe { nil } {
		self.readonly.terminal = self.t
	}
	if action == .print {
		if value is terminal.ActionPrint {
			self.vt_print(value)!
		}
		return
	}
	self.readonly.vt(action, value)!
}

pub fn (mut self TerminalStreamHandler) deinit() {
	self.readonly.deinit()
}

@[heap]
pub struct ScreenClone {
pub:
	opts ScreenCloneOptions
mut:
	terminal terminal.Terminal
}

pub fn ScreenClone.create(opts ScreenCloneOptions) !&ScreenClone {
	return &ScreenClone{
		opts:     opts
		terminal: terminal.Terminal.init(terminal.Options{
			rows: opts.terminal_rows
			cols: opts.terminal_cols
		})!
	}
}

pub fn (mut self ScreenClone) destroy() {
	self.terminal.deinit()
}

pub fn (mut self ScreenClone) benchmark() Benchmark {
	step_fn := match self.opts.mode {
		.noop { screen_clone_step_noop }
		.clone { screen_clone_step_clone }
		.render { screen_clone_step_render }
	}

	return Benchmark.init(voidptr(self), VTable{
		step_fn:     step_fn
		setup_fn:    screen_clone_setup
		teardown_fn: screen_clone_teardown
	})
}

fn run_screen_clone(args []string) ! {
	mut opts := ScreenCloneOptions{}
	cli_args.parse(mut opts, args)!
	mut implementation := ScreenClone.create(opts)!
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn screen_clone_setup(ptr voidptr) ! {
	mut self := unsafe { &ScreenClone(ptr) }
	self.terminal.full_reset()

	mut setup_stream := self.terminal.vt_stream()
	setup_stream.next_slice('\x1b[48;2;20;40;60m'.bytes())!
	for _ in 0 .. int(self.terminal.rows) - 1 {
		setup_stream.next_slice('hello\r\n'.bytes())!
	}
	setup_stream.next_slice('hello'.bytes())!
	setup_stream.deinit()

	mut data := data_file(self.opts.data)!
	if data.present {
		mut stream := self.terminal.vt_stream()
		defer {
			stream.deinit()
		}
		mut buf := []u8{len: 4096}
		for {
			n := data.read(mut buf)!
			if n == 0 {
				break
			}
			stream.next_slice(buf[..n])!
		}
	}
}

fn screen_clone_teardown(ptr voidptr) {
	_ = ptr
}

fn screen_clone_step_noop(ptr voidptr) ! {
	self := unsafe { &ScreenClone(ptr) }
	for _ in 0 .. 1000 {
		screen := *self.terminal.screens.active
		C.witty_benchmark_do_not_optimize_ptr(&screen)
	}
}

fn screen_clone_step_clone(ptr voidptr) ! {
	self := unsafe { &ScreenClone(ptr) }
	for _ in 0 .. 1000 {
		mut cloned_screen := self.terminal.screens.active.clone(terminal.Point.new(.viewport,
			terminal.Coordinate{}), ?terminal.Point(none))!
		C.witty_benchmark_do_not_optimize_ptr(&cloned_screen)
		// Ghostty leaks each clone until exit. Here every clone registers its
		// page storage as Boehm GC roots, and leaking thousands of them overflows
		// the collector's root-set table, so release each clone immediately.
		cloned_screen.deinit()
	}
}

fn screen_clone_step_render(ptr voidptr) ! {
	mut self := unsafe { &ScreenClone(ptr) }
	mut state := terminal.RenderState.empty()
	state.update(mut self.terminal)
	for _ in 0 .. 1000 {
		state.screen = .alternate
		state.update(mut self.terminal)
		C.witty_benchmark_do_not_optimize_ptr(&state)
	}
}

fn read_exact(mut data DataFile, mut buf []u8) !bool {
	mut offset := 0
	for offset < buf.len {
		n := data.read(mut buf[offset..])!
		if n == 0 {
			return false
		}
		offset += n
	}
	return true
}

@[heap]
pub struct OscParser {
pub:
	opts OscParserOptions
mut:
	data   DataFile
	parser osc.Parser
}

pub fn OscParser.create(opts OscParserOptions) &OscParser {
	return &OscParser{
		opts:   opts
		parser: osc.Parser.init(unsafe { nil })
	}
}

pub fn (mut self OscParser) destroy() {
	self.data.close()
	self.parser.deinit()
}

pub fn (mut self OscParser) benchmark() Benchmark {
	return Benchmark.init(voidptr(self), VTable{
		step_fn:     osc_parser_step
		setup_fn:    osc_parser_setup
		teardown_fn: osc_parser_teardown
	})
}

fn run_osc_parser(args []string) ! {
	mut opts := OscParserOptions{}
	cli_args.parse(mut opts, args)!
	mut implementation := OscParser.create(opts)
	defer {
		implementation.destroy()
	}
	implementation.benchmark().run(RunModeOnce{})!
}

fn osc_parser_setup(ptr voidptr) ! {
	mut self := unsafe { &OscParser(ptr) }
	assert !self.data.present
	self.data = data_file(self.opts.data)!
	self.parser.reset()
}

fn osc_parser_teardown(ptr voidptr) {
	mut self := unsafe { &OscParser(ptr) }
	self.data.close()
}

fn osc_parser_step(ptr voidptr) ! {
	mut self := unsafe { &OscParser(ptr) }
	if !self.data.present {
		return
	}

	mut length_bytes := []u8{len: int(sizeof(uint))}
	mut osc_buf := []u8{len: 4096}
	for {
		if !read_exact(mut self.data, mut length_bytes)! {
			return
		}
		mut length := uint(0)
		for index, value in length_bytes {
			length |= uint(value) << u32(index * 8)
		}
		if length > uint(osc_buf.len) {
			return error('OSC payload exceeds buffer')
		}
		if !read_exact(mut self.data, mut osc_buf[..int(length)])! {
			return
		}
		for value in osc_buf[..int(length)] {
			self.parser.next(value)
		}
		command := self.parser.end(0x07)
		if value := command {
			C.witty_benchmark_do_not_optimize_ptr(&value)
		}
		self.parser.reset()
	}
}
