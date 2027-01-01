#ifndef WITTY_QUICK_TERMINAL_WINDOWS_H
#define WITTY_QUICK_TERMINAL_WINDOWS_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>
#include <commctrl.h>

typedef void (*WittyQuickToggle)(void);

static LRESULT CALLBACK witty_quick_proc(HWND hwnd, UINT msg, WPARAM wp,
	LPARAM lp, UINT_PTR id, DWORD_PTR toggle) {
	if (msg == WM_HOTKEY && wp == id) {
		((WittyQuickToggle)toggle)();
		return 0;
	}
	if (msg == WM_NCDESTROY) {
		UnregisterHotKey(hwnd, (int)id);
		RemoveWindowSubclass(hwnd, witty_quick_proc, id);
	}
	return DefSubclassProc(hwnd, msg, wp, lp);
}

static inline int witty_win_register_hotkey(void *hwnd_ptr, int id,
	unsigned int mods, unsigned int vk, WittyQuickToggle toggle) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd || id <= 0 || vk == 0) {
		return 0;
	}
	if (!RegisterHotKey(hwnd, id, mods, vk)) return 0;
	if (SetWindowSubclass(hwnd, witty_quick_proc, id, (DWORD_PTR)toggle)) return 1;
	UnregisterHotKey(hwnd, id);
	return 0;
}

static inline int witty_win_unregister_hotkey(void *hwnd_ptr, int id) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd || id <= 0) {
		return 0;
	}
	RemoveWindowSubclass(hwnd, witty_quick_proc, id);
	return UnregisterHotKey(hwnd, id) ? 1 : 0;
}

static inline int witty_win_get_work_area(void *hwnd_ptr, int *out_x, int *out_y,
	int *out_w, int *out_h) {
	RECT rc;
	memset(&rc, 0, sizeof(rc));
	HWND hwnd = (HWND)hwnd_ptr;
	if (hwnd) {
		HMONITOR mon = MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
		if (mon) {
			MONITORINFO mi;
			memset(&mi, 0, sizeof(mi));
			mi.cbSize = sizeof(mi);
			if (GetMonitorInfoW(mon, &mi)) {
				rc = mi.rcWork;
			}
		}
	}
	if (rc.right <= rc.left || rc.bottom <= rc.top) {
		if (!SystemParametersInfoW(SPI_GETWORKAREA, 0, &rc, 0)) {
			return 0;
		}
	}
	if (out_x) *out_x = (int)rc.left;
	if (out_y) *out_y = (int)rc.top;
	if (out_w) *out_w = (int)(rc.right - rc.left);
	if (out_h) *out_h = (int)(rc.bottom - rc.top);
	return 1;
}

static inline int witty_win_apply_quick_terminal(void *hwnd_ptr, int visible,
	int x, int y, int w, int h) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd) {
		return 0;
	}
	if (!visible) {
		ShowWindow(hwnd, SW_HIDE);
		return 1;
	}
	if (w <= 0 || h <= 0) {
		return 0;
	}
	LONG_PTR style = GetWindowLongPtrW(hwnd, GWL_STYLE);
	SetWindowLongPtrW(hwnd, GWL_STYLE, (style & ~WS_OVERLAPPEDWINDOW) | WS_POPUP);
	if (IsZoomed(hwnd) || IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
	BOOL ok = SetWindowPos(hwnd, HWND_TOPMOST, x, y, w, h, SWP_SHOWWINDOW | SWP_FRAMECHANGED);
	if (!ok) SetWindowLongPtrW(hwnd, GWL_STYLE, style);
	if (ok) {
		SetForegroundWindow(hwnd);
	}
	return ok ? 1 : 0;
}

#endif
#endif

#endif
