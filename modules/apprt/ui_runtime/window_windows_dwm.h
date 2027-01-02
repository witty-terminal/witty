#ifndef WITTY_WINDOW_WINDOWS_DWM_H
#define WITTY_WINDOW_WINDOWS_DWM_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1
#define DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1 19
#endif
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_WINDOW_CORNER_PREFERENCE
#define DWMWA_WINDOW_CORNER_PREFERENCE 33
#endif
#ifndef DWMWA_SYSTEMBACKDROP_TYPE
#define DWMWA_SYSTEMBACKDROP_TYPE 38
#endif

typedef struct witty_dwm_margins {
	int cxLeftWidth;
	int cxRightWidth;
	int cyTopHeight;
	int cyBottomHeight;
} witty_dwm_margins;

typedef HRESULT(WINAPI *witty_dwm_set_attr_fn)(HWND, DWORD, LPCVOID, DWORD);
typedef HRESULT(WINAPI *witty_dwm_extend_frame_fn)(HWND, const witty_dwm_margins *);
typedef HRESULT(WINAPI *witty_set_app_user_model_id_fn)(LPCWSTR);
typedef LONG(WINAPI *witty_reg_get_value_w_fn)(HKEY, LPCWSTR, LPCWSTR, DWORD, LPDWORD, PVOID, LPDWORD);

static inline int witty_win_read_system_dark_mode(void) {
	HMODULE advapi = LoadLibraryW(L"advapi32.dll");
	if (!advapi) {
		return 1;
	}
	witty_reg_get_value_w_fn fn =
		(witty_reg_get_value_w_fn)(void *)GetProcAddress(advapi, "RegGetValueW");
	if (!fn) {
		FreeLibrary(advapi);
		return 1;
	}
	DWORD value = 0;
	DWORD size = sizeof(value);
	const DWORD rrf_rt_reg_dword = 0x00000010;
	LONG rc = fn(HKEY_CURRENT_USER,
		L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
		L"AppsUseLightTheme", rrf_rt_reg_dword, NULL, &value, &size);
	FreeLibrary(advapi);
	if (rc != ERROR_SUCCESS) {
		return 1;
	}
	return value == 0 ? 1 : 0;
}

static inline void witty_win_apply_dwm(void *hwnd_ptr, int dark_mode, int backdrop_type,
	int corner_pref, int extend_frame) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd) {
		return;
	}
	HMODULE dwmapi = LoadLibraryW(L"dwmapi.dll");
	if (!dwmapi) {
		return;
	}
	witty_dwm_set_attr_fn set_attr =
		(witty_dwm_set_attr_fn)(void *)GetProcAddress(dwmapi, "DwmSetWindowAttribute");
	if (set_attr) {
		BOOL dark = dark_mode ? TRUE : FALSE;
		if (FAILED(set_attr(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark)))) {
			set_attr(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1, &dark, sizeof(dark));
		}
		int corner = corner_pref;
		set_attr(hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
		int backdrop = backdrop_type;
		set_attr(hwnd, DWMWA_SYSTEMBACKDROP_TYPE, &backdrop, sizeof(backdrop));
	}
	if (extend_frame) {
		witty_dwm_extend_frame_fn extend_fn =
			(witty_dwm_extend_frame_fn)(void *)GetProcAddress(dwmapi,
				"DwmExtendFrameIntoClientArea");
		if (extend_fn) {
			witty_dwm_margins margins = {-1, -1, -1, -1};
			extend_fn(hwnd, &margins);
		}
	}
	FreeLibrary(dwmapi);
}

static inline void witty_win_set_app_user_model_id(const char *app_id) {
	if (!app_id || !app_id[0]) {
		return;
	}
	HMODULE shell32 = LoadLibraryW(L"shell32.dll");
	if (!shell32) {
		return;
	}
	witty_set_app_user_model_id_fn fn =
		(witty_set_app_user_model_id_fn)(void *)GetProcAddress(shell32,
			"SetCurrentProcessExplicitAppUserModelID");
	if (fn) {
		WCHAR wide[256];
		int written = MultiByteToWideChar(CP_UTF8, 0, app_id, -1, wide, 256);
		if (written > 0) {
			fn(wide);
		}
	}
	FreeLibrary(shell32);
}

static inline int witty_win_set_client_size(void *hwnd_ptr, unsigned int width,
	unsigned int height) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd || width == 0 || height == 0) {
		return 0;
	}
	RECT win_rect;
	RECT client_rect;
	if (!GetWindowRect(hwnd, &win_rect) || !GetClientRect(hwnd, &client_rect)) {
		return 0;
	}
	int extra_w = (win_rect.right - win_rect.left) - (client_rect.right - client_rect.left);
	int extra_h = (win_rect.bottom - win_rect.top) - (client_rect.bottom - client_rect.top);
	return SetWindowPos(hwnd, NULL, 0, 0, (int)width + extra_w, (int)height + extra_h,
		SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE)
		? 1
		: 0;
}

static inline int witty_win_set_window_position(void *hwnd_ptr, int x, int y) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd) {
		return 0;
	}
	return SetWindowPos(hwnd, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)
		? 1
		: 0;
}

static inline void witty_win_set_maximized(void *hwnd_ptr, int maximized) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd || !maximized) {
		return;
	}
	ShowWindow(hwnd, SW_MAXIMIZE);
}

static inline int witty_win_get_geometry(void *hwnd_ptr, int *x, int *y,
	unsigned int *width, unsigned int *height, int *maximized) {
	HWND hwnd = (HWND)hwnd_ptr;
	if (!hwnd || !x || !y || !width || !height || !maximized) {
		return 0;
	}
	BOOL zoomed = IsZoomed(hwnd);
	*maximized = zoomed ? 1 : 0;
	WINDOWPLACEMENT wp;
	wp.length = sizeof(WINDOWPLACEMENT);
	RECT win_rect;
	RECT client_rect;
	if (!GetWindowRect(hwnd, &win_rect) || !GetClientRect(hwnd, &client_rect)) {
		return 0;
	}
	if ((zoomed || IsIconic(hwnd)) && GetWindowPlacement(hwnd, &wp)) {
		RECT border = {0, 0, 0, 0};
		DWORD style = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
		DWORD ex_style = (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
		int b_w = 0;
		int b_h = 0;
		if (AdjustWindowRectEx(&border, style, FALSE, ex_style)) {
			b_w = border.right - border.left;
			b_h = border.bottom - border.top;
		}
		int nw = (wp.rcNormalPosition.right - wp.rcNormalPosition.left) - b_w;
		int nh = (wp.rcNormalPosition.bottom - wp.rcNormalPosition.top) - b_h;
		if (nw <= 0 || nh <= 0) {
			return 0;
		}
		*x = wp.rcNormalPosition.left;
		*y = wp.rcNormalPosition.top;
		*width = (unsigned int)nw;
		*height = (unsigned int)nh;
		return 1;
	}
	int cw = client_rect.right - client_rect.left;
	int ch = client_rect.bottom - client_rect.top;
	if (cw <= 0 || ch <= 0) {
		return 0;
	}
	*x = win_rect.left;
	*y = win_rect.top;
	*width = (unsigned int)cw;
	*height = (unsigned int)ch;
	return 1;
}

#endif
#endif

#endif
