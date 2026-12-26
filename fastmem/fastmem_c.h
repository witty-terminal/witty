#ifndef WITTY_FASTMEM_C_H
#define WITTY_FASTMEM_C_H

#include <stddef.h>
#include <string.h>

static inline void witty_fastmem_copy(void *dest, const void *src, size_t n) {
    if (n) memcpy(dest, src, n);
}

static inline void witty_fastmem_move(void *dest, const void *src, size_t n) {
    if (n) memmove(dest, src, n);
}

#endif
