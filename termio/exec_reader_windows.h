#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <windows.h>

static inline bool witty_pty_peek(HANDLE handle, uint32_t *available) {
    DWORD count = 0;
    bool ok = PeekNamedPipe(handle, NULL, 0, NULL, &count, NULL);
    *available = count;
    return ok;
}

static inline int32_t witty_atomic_load_i32(const volatile int32_t *ptr) {
    return (int32_t)InterlockedCompareExchange((volatile LONG *)ptr, 0, 0);
}

static inline void witty_atomic_store_i32(volatile int32_t *ptr, int32_t val) {
    InterlockedExchange((volatile LONG *)ptr, (LONG)val);
}
