#ifndef WITTY_QUICK_TERMINAL_WINDOWS_H
#define WITTY_QUICK_TERMINAL_WINDOWS_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>
#include <commctrl.h>

// Each Sokol process has one HWND. Keep the launching process's HWND and
// message loop intact, even when the dropdown has been hidden.
#define WITTY_QUICK_TOGGLE (WM_APP + 0x112)
#define WITTY_QUICK_PROP L"Witty.QuickTerminal"
#define WITTY_QUICK_CONTROLLER L"Witty.QuickController"
#define WITTY_QUICK_ID 0x5710

static void (*witty_quick_toggle)(void);
static HWND witty_quick_parent;
static int witty_quick_hiding;
static int witty_quick_autohide;
static int witty_quick_hotkeys;

static BOOL CALLBACK witty_quick_find_parent(HWND hwnd, LPARAM parent) {
	DWORD pid = 0;
	GetWindowThreadProcessId(hwnd, &pid);
	if (pid != (DWORD)parent || !GetPropW(hwnd, WITTY_QUICK_CONTROLLER)) return TRUE;
	witty_quick_parent = hwnd;
	return FALSE;
}

static void witty_quick_hide(HWND hwnd) {
	// ShowWindow can synchronously deliver another WM_ACTIVATE.
	if (witty_quick_hiding || !GetPropW(hwnd, WITTY_QUICK_PROP)) return;
	witty_quick_hiding = 1;
	// Without a working global hotkey leave the taskbar button usable.
	witty_quick_parent = NULL;
	EnumWindows(witty_quick_find_parent, (LPARAM)GetPropW(hwnd, WITTY_QUICK_PROP));
	if (witty_quick_parent && SetTimer(hwnd, WITTY_QUICK_ID, 1000, NULL)) {
		ShowWindow(hwnd, SW_HIDE);
	} else {
		ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
	}
	witty_quick_hiding = 0;
}

static LRESULT CALLBACK witty_quick_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
	UINT_PTR id, DWORD_PTR data) {
	(void)data;
	if (msg == WM_HOTKEY && wp >= WITTY_QUICK_ID && wp < WITTY_QUICK_ID + (UINT)witty_quick_hotkeys) {
		witty_quick_toggle();
		return 0;
	}
	if (GetPropW(hwnd, WITTY_QUICK_PROP)) {
		if (msg == WITTY_QUICK_TOGGLE) {
			witty_quick_toggle();
			return 0;
		}
		if (msg == WM_ACTIVATE && LOWORD(wp) == WA_INACTIVE && witty_quick_autohide &&
			IsWindowVisible(hwnd) && !IsIconic(hwnd)) {
			witty_quick_hide(hwnd);
		}
		if (msg == WM_TIMER && wp == id) {
			// A launcher exit or a configuration reload may remove the shortcut.
			if (!witty_quick_parent || !GetPropW(witty_quick_parent, WITTY_QUICK_CONTROLLER)) {
				KillTimer(hwnd, id);
				witty_quick_parent = NULL;
				if (!IsWindowVisible(hwnd)) ShowWindow(hwnd, SW_SHOWMINNOACTIVE);
			}
			return 0;
		}
	}
	return DefSubclassProc(hwnd, msg, wp, lp);
}

static void witty_quick_unregister(HWND hwnd) {
	RemovePropW(hwnd, WITTY_QUICK_CONTROLLER);
	while (witty_quick_hotkeys) UnregisterHotKey(hwnd, WITTY_QUICK_ID + --witty_quick_hotkeys);
}

static int witty_quick_register(HWND hwnd, unsigned int mods, unsigned int vk) {
	if (!vk || !RegisterHotKey(hwnd, WITTY_QUICK_ID + witty_quick_hotkeys, mods, vk)) return 0;
	witty_quick_hotkeys++;
	SetPropW(hwnd, WITTY_QUICK_CONTROLLER, (HANDLE)(UINT_PTR)1);
	return 1;
}

static int witty_quick_init(HWND hwnd, unsigned int parent, int autohide, void (*toggle)(void)) {
	witty_quick_toggle = toggle;
	witty_quick_autohide = autohide;
	if (!SetWindowSubclass(hwnd, witty_quick_proc, WITTY_QUICK_ID, 0)) return 0;
	if (parent && !GetPropW(hwnd, WITTY_QUICK_PROP)) {
		if (!SetPropW(hwnd, WITTY_QUICK_PROP, (HANDLE)(UINT_PTR)parent)) return 0;
	}
	return 1;
}

static void witty_quick_cleanup(HWND hwnd) {
	witty_quick_unregister(hwnd);
	KillTimer(hwnd, WITTY_QUICK_ID);
	witty_quick_parent = NULL;
	RemovePropW(hwnd, WITTY_QUICK_PROP);
	RemoveWindowSubclass(hwnd, witty_quick_proc, WITTY_QUICK_ID);
}

static BOOL CALLBACK witty_quick_find(HWND hwnd, LPARAM param) {
	DWORD pid = 0;
	GetWindowThreadProcessId(hwnd, &pid);
	if (pid != (DWORD)param || (UINT_PTR)GetPropW(hwnd, WITTY_QUICK_PROP) != GetCurrentProcessId()) return TRUE;
	AllowSetForegroundWindow(pid);
	PostMessageW(hwnd, WITTY_QUICK_TOGGLE, 0, 0);
	return FALSE;
}

static void witty_quick_notify(int pid) {
	EnumWindows(witty_quick_find, (LPARAM)pid);
}

static int witty_quick_focused(HWND hwnd) {
	return IsWindowVisible(hwnd) && !IsIconic(hwnd) && GetForegroundWindow() == hwnd;
}

static int witty_quick_work_area(int mouse, int *x, int *y, int *w, int *h) {
	POINT pt;
	HMONITOR monitor = mouse && GetCursorPos(&pt)
		? MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST)
		: MonitorFromWindow(GetForegroundWindow(), MONITOR_DEFAULTTOPRIMARY);
	MONITORINFO info = {0};
	info.cbSize = sizeof(info);
	RECT rc;
	if (GetMonitorInfoW(monitor, &info)) {
		rc = info.rcWork;
	} else if (!SystemParametersInfoW(SPI_GETWORKAREA, 0, &rc, 0)) {
		return 0;
	}
	*x = rc.left;
	*y = rc.top;
	*w = rc.right - rc.left;
	*h = rc.bottom - rc.top;
	return *w > 0 && *h > 0;
}

static int witty_quick_show(HWND hwnd, int x, int y, int w, int h) {
	// Only the child HWND has the dropdown role. Never restyle the launcher.
	if (!GetPropW(hwnd, WITTY_QUICK_PROP) || w <= 0 || h <= 0) return 0;
	if (IsIconic(hwnd) || IsZoomed(hwnd)) ShowWindow(hwnd, SW_RESTORE);
	LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
	SetWindowLongPtrW(hwnd, GWL_STYLE, (style & ~WS_OVERLAPPEDWINDOW) | WS_POPUP);
	if (!SetWindowPos(hwnd, HWND_TOPMOST, x, y, w, h, SWP_SHOWWINDOW | SWP_FRAMECHANGED)) {
		SetWindowLongPtrW(hwnd, GWL_STYLE, style);
		return 0;
	}
	KillTimer(hwnd, WITTY_QUICK_ID);
	witty_quick_parent = NULL;
	SetForegroundWindow(hwnd);
	return 1;
}

#endif
#endif
#endif
