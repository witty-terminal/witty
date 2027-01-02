#include <stdbool.h>
#include <stddef.h>
#include <wchar.h>

/* Pure CLI classification helpers shared with unit tests on every platform. */
static bool witty_com_starts_with(const wchar_t *s, const wchar_t *prefix) {
	if (!s || !prefix) {
		return false;
	}
	while (*prefix) {
		if (*s++ != *prefix++) {
			return false;
		}
	}
	return true;
}

static bool witty_com_is_exact_cli_flag(const wchar_t *arg) {
	static const wchar_t *const flags[] = {
		L"--version",
		L"-v",
		L"--help",
		L"-h",
		L"--headless",
		L"--agent",
		L"--mcp",
		L"--validate-config",
		L"--show-config",
		L"--list-fonts",
		L"--list-themes",
		L"--list-keybinds",
		L"--list-actions",
		L"--list-colors",
		L"--list-unicode-tables",
		L"--screenshot",
	};
	for (size_t i = 0; i < sizeof(flags) / sizeof(flags[0]); i++) {
		if (wcscmp(arg, flags[i]) == 0) {
			return true;
		}
	}
	return false;
}

static bool witty_com_is_cli_subcommand(const wchar_t *arg) {
	static const wchar_t *const subcmds[] = {
		L"mcp",
		L"agent",
		L"session",
		L"screen",
	};
	for (size_t i = 0; i < sizeof(subcmds) / sizeof(subcmds[0]); i++) {
		if (wcscmp(arg, subcmds[i]) == 0) {
			return true;
		}
	}
	return false;
}

static bool witty_com_is_cli_invocation(int argc, wchar_t *const *argv) {
	if (argc <= 1 || !argv) {
		return false;
	}
	for (int i = 1; i < argc; i++) {
		const wchar_t *arg = argv[i];
		if (!arg || arg[0] == L'\0') {
			continue;
		}
		if (wcscmp(arg, L"-e") == 0 || wcscmp(arg, L"--command") == 0) {
			break;
		}
		if (arg[0] == L'+') {
			return true;
		}
		if (witty_com_is_exact_cli_flag(arg)) {
			return true;
		}
		if (witty_com_starts_with(arg, L"--list-")
			|| witty_com_starts_with(arg, L"--screenshot=")) {
			return true;
		}
		if (i == 1 && witty_com_is_cli_subcommand(arg)) {
			return true;
		}
	}
	return false;
}

#if !defined(WITTY_COM_TEST_ONLY)
#if defined(_WIN32)
#include <windows.h>
#include <shellapi.h>
#include <stdlib.h>

static const wchar_t *witty_com_skip_argv0(const wchar_t *cmd_line) {
	const wchar_t *p = cmd_line;
	if (!p) {
		return L"";
	}
	if (*p == L'"') {
		p++;
		while (*p && *p != L'"') {
			p++;
		}
		if (*p == L'"') {
			p++;
		}
	} else {
		while (*p && *p != L' ' && *p != L'\t') {
			p++;
		}
	}
	return p;
}

static bool witty_com_build_sibling_exe(wchar_t *out, size_t out_cap) {
	DWORD len = GetModuleFileNameW(NULL, out, (DWORD)out_cap);
	if (len == 0 || len >= (DWORD)out_cap) {
		return false;
	}
	wchar_t *last_sep = NULL;
	for (DWORD i = 0; i < len; i++) {
		if (out[i] == L'\\' || out[i] == L'/') {
			last_sep = &out[i];
		}
	}
	if (!last_sep) {
		return false;
	}
	const wchar_t *exe_name = L"witty.exe";
	size_t dir_len = (size_t)(last_sep - out + 1);
	size_t name_len = wcslen(exe_name);
	if (dir_len + name_len + 1 > out_cap) {
		return false;
	}
	wmemcpy(last_sep + 1, exe_name, name_len + 1);
	return true;
}

int main(void) {
	int argc = 0;
	LPWSTR raw_cmd = GetCommandLineW();
	LPWSTR *argv = CommandLineToArgvW(raw_cmd, &argc);
	bool is_cli = argv ? witty_com_is_cli_invocation(argc, argv) : false;
	if (argv) {
		LocalFree(argv);
	}

	wchar_t exe_path[4096];
	if (!witty_com_build_sibling_exe(exe_path, sizeof(exe_path) / sizeof(exe_path[0]))) {
		return 1;
	}

	const wchar_t *tail = witty_com_skip_argv0(raw_cmd);
	size_t exe_len = wcslen(exe_path);
	size_t tail_len = wcslen(tail);
	size_t cmd_cap = exe_len + tail_len + 3;
	wchar_t *child_cmd = (wchar_t *)malloc(cmd_cap * sizeof(wchar_t));
	if (!child_cmd) {
		return 1;
	}
	child_cmd[0] = L'"';
	wmemcpy(child_cmd + 1, exe_path, exe_len);
	child_cmd[1 + exe_len] = L'"';
	wmemcpy(child_cmd + 2 + exe_len, tail, tail_len + 1);

	STARTUPINFOW si;
	PROCESS_INFORMATION pi;
	ZeroMemory(&si, sizeof(si));
	si.cb = sizeof(si);
	ZeroMemory(&pi, sizeof(pi));

	BOOL inherit = is_cli ? TRUE : FALSE;
	DWORD flags = is_cli ? 0 : (DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP);
	BOOL ok = CreateProcessW(exe_path, child_cmd, NULL, NULL, inherit, flags, NULL, NULL, &si, &pi);
	free(child_cmd);
	if (!ok) {
		return 1;
	}

	int exit_code = 0;
	if (is_cli) {
		WaitForSingleObject(pi.hProcess, INFINITE);
		DWORD child_exit = 0;
		if (GetExitCodeProcess(pi.hProcess, &child_exit)) {
			exit_code = (int)child_exit;
		} else {
			exit_code = 1;
		}
	}
	CloseHandle(pi.hThread);
	CloseHandle(pi.hProcess);
	return exit_code;
}
#else
int main(void) {
	return 0;
}
#endif
#endif
