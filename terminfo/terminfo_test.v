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
	assert witty.capabilities.len == 285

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
	assert string_count == 263

	// The encoded entry starts with the name line and the first capability.
	encoded := witty.encode()
	assert encoded.starts_with('xterm-witty|witty|Witty,\n\tam,\n')
	assert encoded.ends_with(',\n')

	for required in ['\tTc,', '\tRGB,', '\tSu,', '\tEsgr,', '\tfullkbd,', '\tSmulx=',
		'\tSmol=\\E[53m,', '\tSetulc=', '\tSetulc1=\\E[58:5:%p1%dm,', '\tol=\\E[59m,',
		'\tCs=\\E]12;%p1%s\\007,', '\tCr=\\E]112\\007,', '\tMs=', '\tHls=', '\tSwd=\\E]7;,',
		'\tSpb=', '\tSpt=', '\tSync=', '\tBE=', '\tBD=', '\tEnbp=', '\tDsbp=', '\tPS=',
		'\tPE=', '\tEneks=', '\tDseks=', '\tXM=', '\txm=', '\tsmcup=', '\trmcup=', '\tfe=',
		'\tfd=', '\tEnfcs=', '\tDsfcs=', '\txr=\\EP>\\\\|[ -~]+\\E\\\\,'] {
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

	info_code, info_out := run_tool(infocmp_bin, ['-x', 'xterm-witty'], {
		'TERMINFO': db_dir
	})
	assert info_code == 0, 'infocmp -x failed: ${info_out}'
	for expected in ['RGB', 'Esgr', 'Cs=\\E]12;%p1%s\\007', 'Cr=\\E]112\\007', 'Smol=\\E[53m',
		'Setulc1=\\E[58:5:%p1%dm', 'ol=\\E[59m', 'Enbp=\\E[?2004h', 'Dsbp=\\E[?2004l',
		'Enfcs=\\E[?1004h', 'Dsfcs=\\E[?1004l', 'Eneks=\\E[>4;2m', 'Dseks=\\E[>4m',
		'Hls=\\E]8;', 'Swd=\\E]7;', 'Spb=\\E]9;4;%p1%d;%p2%d\\E\\\\', 'Spt=\\E]22;%p1%s\\007',
		'xr=\\EP>\\\\|[ -~]+\\E\\\\'] {
		assert info_out.contains(expected), 'infocmp missing ${expected}: ${info_out}'
	}
	assert !info_out.contains('[ -~]+a\\E')
}
