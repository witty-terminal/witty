#ifndef WITTY_INPUT_WINDOWS_H
#define WITTY_INPUT_WINDOWS_H

#ifndef MAPVK_VK_TO_VSC_EX
#define MAPVK_VK_TO_VSC_EX 4
#endif

/* Pure scancode synthesis helper matching upstream vlang/v#39824.
 * Hardware events with a non-zero scancode byte are returned untouched.
 * When wScan == 0 (TouchCursor, AutoHotkey, PowerToys, SendInput), maps the
 * virtual key and sets bit 0x100 for extended navigation/modifier keys so they
 * do not collide with numpad keys in sokol_app.h's keycodes[] table. */
static inline int witty_win_scancode_from_vk(unsigned int vk, unsigned int lparam_hiword,
	unsigned int mapped_vsc) {
	int scancode = (int)(lparam_hiword & 0x1FFu);
	if ((scancode & 0xFF) != 0) {
		return scancode;
	}
	if (vk == 0x13u /* VK_PAUSE */) {
		return 0x045;
	}
	if (mapped_vsc == 0u) {
		return scancode;
	}
	int extended = (scancode & 0x100) != 0;
	if ((mapped_vsc & 0xFF00u) == 0xE000u || (mapped_vsc & 0xFF00u) == 0xE100u) {
		extended = 1;
	}
	switch (vk) {
	case 0x25u: /* VK_LEFT */
	case 0x27u: /* VK_RIGHT */
	case 0x26u: /* VK_UP */
	case 0x28u: /* VK_DOWN */
	case 0x24u: /* VK_HOME */
	case 0x23u: /* VK_END */
	case 0x21u: /* VK_PRIOR */
	case 0x22u: /* VK_NEXT */
	case 0x2Du: /* VK_INSERT */
	case 0x2Eu: /* VK_DELETE */
	case 0x6Fu: /* VK_DIVIDE */
	case 0x90u: /* VK_NUMLOCK */
	case 0x2Cu: /* VK_SNAPSHOT */
	case 0xA3u: /* VK_RCONTROL */
	case 0xA5u: /* VK_RMENU */
	case 0x5Bu: /* VK_LWIN */
	case 0x5Cu: /* VK_RWIN */
	case 0x5Du: /* VK_APPS */
		extended = 1;
		break;
	default:
		break;
	}
	return (extended ? 0x100 : 0) | (int)(mapped_vsc & 0xFFu);
}

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>

static const WCHAR *const WITTY_KEY_FIX_ORIG_PROC_PROP = L"WittyKeyFixOrigProc";

static LRESULT CALLBACK witty_win_key_scancode_proc(HWND hwnd, UINT msg, WPARAM wParam,
	LPARAM lParam) {
	WNDPROC orig = (WNDPROC)GetPropW(hwnd, WITTY_KEY_FIX_ORIG_PROC_PROP);
	if (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN || msg == WM_KEYUP || msg == WM_SYSKEYUP) {
		unsigned int hi = (unsigned int)HIWORD(lParam);
		if ((hi & 0xFFu) == 0u) {
			unsigned int vk = (unsigned int)wParam;
			unsigned int mapped = (vk == VK_PAUSE) ? 0x045u
				: (unsigned int)MapVirtualKeyW(vk, MAPVK_VK_TO_VSC_EX);
			int fixed = witty_win_scancode_from_vk(vk, hi, mapped);
			lParam = (lParam & ~(LPARAM)0x01FF0000) | (((LPARAM)(fixed & 0x1FF)) << 16);
		}
	}
	if (msg == WM_NCDESTROY) {
		RemovePropW(hwnd, WITTY_KEY_FIX_ORIG_PROC_PROP);
		if (orig) {
			SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)orig);
			return CallWindowProcW(orig, hwnd, msg, wParam, lParam);
		}
		return DefWindowProcW(hwnd, msg, wParam, lParam);
	}
	if (orig) {
		return CallWindowProcW(orig, hwnd, msg, wParam, lParam);
	}
	return DefWindowProcW(hwnd, msg, wParam, lParam);
}

static inline void witty_win_install_key_scancode_fix(void *hwnd_ptr) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd || GetPropW(hwnd, WITTY_KEY_FIX_ORIG_PROC_PROP) != NULL) {
		return;
	}
	WNDPROC orig = (WNDPROC)GetWindowLongPtrW(hwnd, GWLP_WNDPROC);
	if (!orig || orig == witty_win_key_scancode_proc) {
		return;
	}
	if (SetPropW(hwnd, WITTY_KEY_FIX_ORIG_PROC_PROP, (HANDLE)orig)) {
		SetWindowLongPtrW(hwnd, GWLP_WNDPROC, (LONG_PTR)witty_win_key_scancode_proc);
	}
}

#endif
#endif

#endif
