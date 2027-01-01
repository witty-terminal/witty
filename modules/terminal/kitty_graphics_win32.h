#ifndef WITTY_KITTY_GRAPHICS_WIN32_H
#define WITTY_KITTY_GRAPHICS_WIN32_H

#ifdef _WIN32

#include <io.h>
#include <windows.h>

static inline int witty_kitty_is_ascii_alpha(WCHAR c) {
    return (c >= L'A' && c <= L'Z') || (c >= L'a' && c <= L'z');
}

/*
 * Verify that an opened CRT file descriptor resolves to a canonical local
 * drive-absolute path (\\?\X:\...), rejecting UNC shares (\\?\UNC\...),
 * volume GUIDs, and device paths.
 */
static inline int witty_kitty_is_canonical_drive_absolute_fd(int fd) {
    HANDLE handle = (HANDLE)_get_osfhandle(fd);
    if (handle == INVALID_HANDLE_VALUE || handle == NULL) {
        return 0;
    }
    WCHAR stack_buf[512];
    WCHAR *buf = stack_buf;
    DWORD cap = (DWORD)(sizeof(stack_buf) / sizeof(stack_buf[0]));
    DWORD len = GetFinalPathNameByHandleW(
        handle, buf, cap, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    if (len == 0) {
        return 0;
    }
    if (len >= cap) {
        cap = len + 1;
        buf = (WCHAR *)HeapAlloc(GetProcessHeap(), 0, (SIZE_T)cap * sizeof(WCHAR));
        if (buf == NULL) {
            return 0;
        }
        len = GetFinalPathNameByHandleW(
            handle, buf, cap, FILE_NAME_NORMALIZED | VOLUME_NAME_DOS);
    }
    int ok = 0;
    if (len >= 7 && len < cap &&
        buf[0] == L'\\' && buf[1] == L'\\' && buf[2] == L'?' && buf[3] == L'\\' &&
        witty_kitty_is_ascii_alpha(buf[4]) && buf[5] == L':' && buf[6] == L'\\') {
        ok = 1;
    }
    if (buf != stack_buf) {
        HeapFree(GetProcessHeap(), 0, buf);
    }
    return ok;
}

#endif

#endif
