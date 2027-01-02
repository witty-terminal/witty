module configpkg

fn test_resolve_windows_default_shell_precedence() {
	src1, sh1 := resolve_windows_default_shell(true, true, 'C:\\Windows\\System32\\cmd.exe')
	assert src1 == 'path'
	assert sh1 == 'pwsh.exe'

	src2, sh2 := resolve_windows_default_shell(false, true, 'C:\\Windows\\System32\\cmd.exe')
	assert src2 == 'path'
	assert sh2 == 'powershell.exe'

	src3, sh3 := resolve_windows_default_shell(false, false, '  C:\\Windows\\System32\\cmd.exe  ')
	assert src3 == 'env'
	assert sh3 == 'C:\\Windows\\System32\\cmd.exe'

	src4, sh4 := resolve_windows_default_shell(false, false, '   ')
	assert src4 == 'fallback'
	assert sh4 == 'cmd.exe'

	src5, sh5 := resolve_windows_default_shell(false, false, '')
	assert src5 == 'fallback'
	assert sh5 == 'cmd.exe'
}
