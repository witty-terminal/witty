#ifndef WITTY_COLOR_SCHEME_WINDOWS_H
#define WITTY_COLOR_SCHEME_WINDOWS_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>
#include <stdint.h>

typedef LONG(WINAPI *witty_theme_reg_get_value_w_fn)(HKEY, LPCWSTR, LPCWSTR, DWORD, LPDWORD, PVOID, LPDWORD);

static inline int witty_query_apps_use_light_theme(uint32_t *out_value) {
	if (!out_value) {
		return 0;
	}
	HMODULE advapi = LoadLibraryW(L"advapi32.dll");
	if (!advapi) {
		return 0;
	}
	witty_theme_reg_get_value_w_fn fn =
		(witty_theme_reg_get_value_w_fn)(void *)GetProcAddress(advapi, "RegGetValueW");
	if (!fn) {
		FreeLibrary(advapi);
		return 0;
	}
	DWORD value = 0;
	DWORD size = sizeof(value);
	const DWORD rrf_rt_reg_dword = 0x00000010;
	LONG rc = fn(HKEY_CURRENT_USER,
		L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
		L"AppsUseLightTheme", rrf_rt_reg_dword, NULL, &value, &size);
	FreeLibrary(advapi);
	if (rc != ERROR_SUCCESS) {
		return 0;
	}
	*out_value = (uint32_t)value;
	return 1;
}

#endif
#endif

#endif
