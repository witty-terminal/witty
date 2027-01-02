#ifndef WITTY_PTY_WINDOWS_VERSION_H
#define WITTY_PTY_WINDOWS_VERSION_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <stdint.h>
#include <windows.h>

typedef struct witty_os_version_info_w {
	ULONG dwOSVersionInfoSize;
	ULONG dwMajorVersion;
	ULONG dwMinorVersion;
	ULONG dwBuildNumber;
	ULONG dwPlatformId;
	WCHAR szCSDVersion[128];
} witty_os_version_info_w;

typedef LONG(WINAPI *witty_rtl_get_version_fn)(witty_os_version_info_w *);

static inline uint32_t witty_windows_build_number(void) {
	HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
	if (!ntdll) {
		return 0;
	}
	witty_rtl_get_version_fn fn =
		(witty_rtl_get_version_fn)(void *)GetProcAddress(ntdll, "RtlGetVersion");
	if (!fn) {
		return 0;
	}
	witty_os_version_info_w info;
	ZeroMemory(&info, sizeof(info));
	info.dwOSVersionInfoSize = sizeof(info);
	if (fn(&info) != 0) {
		return 0;
	}
	return (uint32_t)info.dwBuildNumber;
}

#endif
#endif

#endif
