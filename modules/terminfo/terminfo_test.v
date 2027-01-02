module terminfo

import os

// Ports of the two tests in ghostty/src/terminfo/Source.zig.

fn test_xtgettcap_map() {
	src := Source{
		names: [
			'witty',
			'xterm-witty',
			'Witty',
		]
		capabilities: [
			Capability{ name: 'am', value: CapabilityValueBoolean{} },
			Capability{ name: 'colors', value: CapabilityValueNumeric{ value: 256 } },
			Capability{ name: 'kx', value: CapabilityValueString{ value: '^?' } },
			Capability{ name: 'kbs', value: CapabilityValueString{ value: '^H' } },
			Capability{ name: 'kf1', value: CapabilityValueString{ value: '\\EOP' } },
			Capability{ name: 'Smulx', value: CapabilityValueString{ value: '\\E[4:%p1%dm' } },
		]
	}

	m := src.xtgettcap_map()
	assert m[hexencode('am')] == '\x1bP1+r616D\x1b\\'
	assert m[hexencode('kx')] == '\x1bP1+r6B78=7F\x1b\\'
	assert m[hexencode('kbs')] == '\x1bP1+r6B6273=08\x1b\\'
	assert m[hexencode('kf1')] == '\x1bP1+r6B6631=1B4F50\x1b\\'
	assert m[hexencode('Smulx')] == '\x1bP1+r536D756C78=5C455B343A25703125646D\x1b\\'
}

fn test_encode() {
	src := Source{
		names: [
			'witty',
			'xterm-witty',
			'Witty',
		]
		capabilities: [
			Capability{ name: 'am', value: CapabilityValueBoolean{} },
			Capability{ name: 'ccc', value: CapabilityValueCanceled{} },
			Capability{ name: 'colors', value: CapabilityValueNumeric{ value: 256 } },
			Capability{ name: 'bel', value: CapabilityValueString{ value: '^G' } },
		]
	}

	expected := 'witty|xterm-witty|Witty,\n' + '\tam,\n' + '\tccc@,\n' +
		'\tcolors#256,\n' + '\tbel=^G,\n'
	assert src.encode() == expected
}

// The Witty entry renames the terminal while retaining the source capabilities.
fn test_witty_terminfo_entry() {
	assert sizeof(CapabilityValueTag) == 1
	assert u8(CapabilityValueTag.canceled) == 0
	assert u8(CapabilityValueTag.boolean) == 1
	assert u8(CapabilityValueTag.numeric) == 2
	assert u8(CapabilityValueTag.string) == 3
	assert witty.names == ['xterm-witty', 'witty', 'Witty']
	assert witty.capabilities.len == 277

	// Spot-check one of each value kind, in source order.
	assert witty.capabilities[0].name == 'am'
	assert witty.capabilities[0].value.tag() == .boolean
	assert witty.capabilities[0].value is CapabilityValueBoolean

	mut numeric_count := 0
	mut string_count := 0
	mut boolean_count := 0
	for cap in witty.capabilities {
		match cap.value {
			CapabilityValueNumeric { numeric_count++ }
			CapabilityValueString { string_count++ }
			CapabilityValueBoolean { boolean_count++ }
			CapabilityValueCanceled { assert false, 'no canceled capability in the source entry' }
		}
	}
	assert boolean_count == 17
	assert numeric_count == 5
	assert string_count == 255

	// The encoded entry starts with the name line and the first capability.
	encoded := witty.encode()
	assert encoded.starts_with('xterm-witty|witty|Witty,\n\tam,\n')
	assert encoded.ends_with(',\n')

	for required in ['\tTc,', '\tRGB,', '\tSu,', '\tEsgr,', '\tfullkbd,', '\tSmulx=',
		'\tSmol=\\E[53m,', '\tRmol=\\E[55m,', '\tSetulc=', '\tSetulc1=\\E[58:5:%p1%dm,', '\tol=\\E[59m,',
		'%?%p5%t;2%;',
		'\tCs=\\E]12;%p1%s\\007,', '\tCr=\\E]112\\007,', '\tMs=', '\tHls=', '\tSync=',
		'\tBE=', '\tBD=', '\tPS=', '\tPE=', '\tXM=', '\txm=', '\tsmcup=', '\trmcup=',
		'\tfe=', '\tfd=', '\txr=\\EP>\\\\|[ -~]+\\E\\\\,'] {
		assert encoded.contains(required), 'missing required capability ${required}'
	}
	assert !encoded.contains('[ -~]+a\\E')
	assert !encoded.contains('%&%d%;m')

	tcap := witty.xtgettcap_map()
	assert tcap[hexencode('TN')] == '\x1bP1+r544E=${hexencode("xterm-witty")}\x1b\\'
	assert tcap[hexencode('Tc')] == '\x1bP1+r5463\x1b\\'
	assert tcap[hexencode('RGB')] == '\x1bP1+r524742=38\x1b\\'
	assert tcap[hexencode('Cs')] == '\x1bP1+r${hexencode("Cs")}=${hexencode("\\E]12;%p1%s\\007")}\x1b\\'
	assert tcap[hexencode('Cr')] == '\x1bP1+r${hexencode("Cr")}=${hexencode("\x1b]112\\007")}\x1b\\'
	assert tcap[hexencode('Smol')] == '\x1bP1+r${hexencode("Smol")}=${hexencode("\x1b[53m")}\x1b\\'
	assert tcap[hexencode('Rmol')] == '\x1bP1+r${hexencode("Rmol")}=${hexencode("\x1b[55m")}\x1b\\'
	assert tcap[hexencode('Su')] == '\x1bP1+r${hexencode("Su")}\x1b\\'
	assert tcap[hexencode('Smulx')] == '\x1bP1+r${hexencode("Smulx")}=${hexencode("\\E[4:%p1%dm")}\x1b\\'
	assert tcap[hexencode('Setulc')] == '\x1bP1+r${hexencode("Setulc")}=${hexencode("\\E[58:2::%p1%{65536}%/%d:%p1%{256}%/%{255}%&%d:%p1%{255}%&%dm")}\x1b\\'
	assert tcap[hexencode('xr')] == '\x1bP1+r${hexencode("xr")}=${hexencode("\x1bP>\\\\|[ -~]+\x1b\\\\")}\x1b\\'
}

fn run_tool(exe string, args []string, extra_env map[string]string) (int, string) {
	mut p := os.new_process(exe)
	p.set_args(args)
	p.set_redirect_stdio()
	if extra_env.len > 0 {
		mut env := os.environ()
		for k, v in extra_env {
			env[k] = v
		}
		p.set_environment(env)
	}
	p.run()
	mut out := p.stdout_slurp()
	out += p.stderr_slurp()
	p.wait()
	code := p.code
	p.close()
	return code, out
}

fn test_witty_terminfo_compiles_with_tic() {
	tic_bin := os.find_abs_path_of_executable('tic') or { return }
	infocmp_bin := os.find_abs_path_of_executable('infocmp') or { return }
	tmp_dir := os.join_path(os.temp_dir(), 'witty_terminfo_test_${os.getpid()}')
	os.rmdir_all(tmp_dir) or {}
	os.mkdir_all(tmp_dir) or { panic(err) }
	defer {
		os.rmdir_all(tmp_dir) or {}
	}
	ti_path := os.join_path(tmp_dir, 'witty.ti')
	db_dir := os.join_path(tmp_dir, 'db')
	os.mkdir_all(db_dir) or { panic(err) }
	os.write_file(ti_path, witty.encode()) or { panic(err) }

	check_code, check_out := run_tool(tic_bin, ['-c', '-x', ti_path], {})
	assert check_code == 0, 'tic -c -x failed: ${check_out}'
	assert !check_out.contains('Setulc'), 'unexpected Setulc warning: ${check_out}'

	compile_code, compile_out := run_tool(tic_bin, ['-x', '-o', db_dir, ti_path], {})
	assert compile_code == 0, 'tic -x failed: ${compile_out}'

	// Keep the compiled entry within macOS ncurses 5.7 MAX_ENTRY_SIZE (4096 bytes)
	// and using legacy 16-bit terminfo magic (0x011a).
	compiled_path := if os.exists(os.join_path(db_dir, 'x', 'xterm-witty')) {
		os.join_path(db_dir, 'x', 'xterm-witty')
	} else {
		os.join_path(db_dir, '78', 'xterm-witty')
	}
	compiled_bytes := os.read_bytes(compiled_path) or { panic(err) }
	assert compiled_bytes.len <= 4096, 'compiled xterm-witty is ${compiled_bytes.len} bytes (> 4096 macOS ncurses 5.7 limit)'
	assert compiled_bytes.len >= 2 && compiled_bytes[0] == 0x1a && compiled_bytes[1] == 0x01, 'expected legacy 16-bit terminfo magic 0x011a, got 0x${compiled_bytes[1]:02x}${compiled_bytes[0]:02x}'

	$if !windows {
		info_code, info_out := run_tool(infocmp_bin, ['-x', 'xterm-witty'], {
			'TERMINFO': db_dir
		})
		assert info_code == 0, 'infocmp -x failed: ${info_out}'
		// ncurses 5.7 (macOS) escapes ':' as '\:' in reconstructed infocmp output.
		normalized := info_out.replace('\\:', ':')
		for expected in ['RGB', 'Su', 'Esgr', 'Cs=\\E]12;%p1%s\\007', 'Cr=\\E]112\\007',
			'Smulx=\\E[4:%p1%dm', 'Setulc=\\E[58:2::', 'Smol=\\E[53m', 'Rmol=\\E[55m',
			'Setulc1=\\E[58:5:%p1%dm', 'ol=\\E[59m', '%?%p5%t;2%;', 'Hls=\\E]8;',
			'xr=\\EP>\\\\|[ -~]+\\E\\\\'] {
			assert normalized.contains(expected), 'infocmp missing ${expected}: ${info_out}'
		}
		assert !normalized.contains('[ -~]+a\\E')
	}
	_ = infocmp_bin
}
