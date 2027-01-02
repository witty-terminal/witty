#ifndef WITTY_QUICK_TERMINAL_WINDOWS_TEST_H
#define WITTY_QUICK_TERMINAL_WINDOWS_TEST_H

#include "quick_terminal_windows.h"

static void witty_test_toggle(void) {}

// Exercise the real subclass and Win32 styles with two HWNDs. Mark the
// launcher as a controller without reserving a system-wide shortcut.
static int witty_test_quick_isolation(int show, BOOL topmost) {
	HWND main_hwnd = CreateWindowExW(topmost ? WS_EX_TOPMOST : 0, L"STATIC", L"Launcher",
		WS_OVERLAPPEDWINDOW, 80, 90, 520, 350, NULL, NULL, NULL, NULL);
	if (!main_hwnd) return 0;
	HWND child = CreateWindowExW(0, L"STATIC", L"Dropdown", WS_OVERLAPPEDWINDOW,
		20, 40, 300, 200, NULL, NULL, NULL, NULL);
	if (!child) {
		DestroyWindow(main_hwnd);
		return 0;
	}
	ShowWindow(main_hwnd, show);
	WINDOWPLACEMENT before = {0}, after = {0};
	before.length = after.length = sizeof(before);
	LONG_PTR style = GetWindowLongPtrW(main_hwnd, GWL_STYLE);
	RECT first, last;
	BOOL ok = GetWindowRect(main_hwnd, &first) && GetWindowPlacement(main_hwnd, &before)
		&& SetPropW(main_hwnd, WITTY_QUICK_CONTROLLER, (HANDLE)(UINT_PTR)1)
		&& witty_quick_init(child, GetCurrentProcessId(), 1, witty_test_toggle)
		&& !witty_quick_show(main_hwnd, 0, 0, 700, 200);
	witty_quick_hide(main_hwnd);
	for (int i = 0; ok && i < 2; i++) {
		ok = witty_quick_show(child, 0, 0, 700, 200)
			&& IsWindowVisible(child)
			&& !(GetWindowLongPtrW(child, GWL_STYLE) & WS_CAPTION)
			&& (GetWindowLongPtrW(child, GWL_EXSTYLE) & WS_EX_TOPMOST);
		if (i == 0) witty_quick_hide(child);
		else SendMessageW(child, WM_ACTIVATE, WA_INACTIVE, 0);
		ok = ok && !IsWindowVisible(child) && IsWindowVisible(main_hwnd)
			&& GetWindowLongPtrW(main_hwnd, GWL_STYLE) == style
			&& !!(GetWindowLongPtrW(main_hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST) == topmost
			&& GetWindowPlacement(main_hwnd, &after)
			&& before.showCmd == after.showCmd
			&& GetWindowRect(main_hwnd, &last) && EqualRect(&first, &last)
			&& EqualRect(&before.rcNormalPosition, &after.rcNormalPosition);
	}
	witty_quick_cleanup(child);
	RemovePropW(main_hwnd, WITTY_QUICK_CONTROLLER);
	DestroyWindow(child);
	DestroyWindow(main_hwnd);
	return ok;
}
#endif
