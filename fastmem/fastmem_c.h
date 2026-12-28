#ifndef WITTY_FASTMEM_C_H
#define WITTY_FASTMEM_C_H

#include <stddef.h>
#include <string.h>

#if defined(__GNUC__) || defined(__clang__)
#define WITTY_FASTMEM_RESTRICT __restrict__
#else
#define WITTY_FASTMEM_RESTRICT
#endif

static inline void witty_fastmem_copy(void * WITTY_FASTMEM_RESTRICT dest, const void * WITTY_FASTMEM_RESTRICT src, size_t n) {
    if (n) memcpy(dest, src, n);
}

static inline void witty_fastmem_move(void *dest, const void *src, size_t n) {
    if (n) memmove(dest, src, n);
}

static inline void witty_fastmem_zero(void *dest, size_t n) {
    if (n) memset(dest, 0, n);
}

static inline void witty_fastmem_set(void *dest, int value, size_t n) {
    if (n) memset(dest, value, n);
}

#endif
