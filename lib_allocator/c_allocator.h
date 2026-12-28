/* Translation of Zig 0.15.2 std.heap.CAllocator's libc operations. */
#ifndef WITTY_LIB_C_ALLOCATOR_H
#define WITTY_LIB_C_ALLOCATOR_H
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#if defined(__APPLE__)
/* V's generated C can suppress the SDK's typed malloc declarations. */
extern size_t malloc_size(const void *ptr);
#elif defined(__linux__) || defined(__FreeBSD__) || defined(_WIN32)
#include <malloc.h>
#endif

#if defined(__unix__) || defined(__APPLE__)
#define WITTY_HAS_POSIX_MEMALIGN 1
#else
#define WITTY_HAS_POSIX_MEMALIGN 0
#endif

#if (defined(__linux__) || defined(__APPLE__) || defined(__FreeBSD__)) && !defined(__EMSCRIPTEN__)
#include <sys/mman.h>
#include <unistd.h>
#endif

#if defined(__GNUC__) || defined(__clang__)
#define WITTY_ALLOC_RESTRICT __restrict__
#else
#define WITTY_ALLOC_RESTRICT
#endif

static void *witty_c_aligned_alloc(size_t len, uint8_t alignment) {
    if (alignment >= sizeof(size_t) * 8) return NULL;
    const size_t bytes = (size_t)1 << alignment;
#if WITTY_HAS_POSIX_MEMALIGN
    if (bytes <= sizeof(void *) * 2) {
        return malloc(len == 0 ? 1 : len);
    }
    void *ptr = NULL;
    const size_t effective = bytes > sizeof(size_t) ? bytes : sizeof(size_t);
    return posix_memalign(&ptr, effective, len) == 0 ? ptr : NULL;
#else
    if (len > SIZE_MAX - bytes + 1 - sizeof(size_t)) return NULL;
    void *raw = malloc(len + bytes - 1 + sizeof(size_t));
    if (!raw) return NULL;
    uintptr_t address = ((uintptr_t)raw + sizeof(size_t) + bytes - 1) & ~(bytes - 1);
    ((void **)address)[-1] = raw;
    return (void *)address;
#endif
}

static void witty_c_aligned_free(void *ptr) {
#if WITTY_HAS_POSIX_MEMALIGN
    free(ptr);
#else
    free(((void **)ptr)[-1]);
#endif
}

static size_t witty_c_aligned_size(void *ptr) {
#if !WITTY_HAS_POSIX_MEMALIGN
    void *raw = ((void **)ptr)[-1];
    size_t delta = (uintptr_t)ptr - (uintptr_t)raw;
#else
    void *raw = ptr;
    size_t delta = 0;
#endif
#if defined(__APPLE__)
    return malloc_size(raw) - delta;
#elif defined(__linux__) || defined(__FreeBSD__)
    return malloc_usable_size(raw) - delta;
#elif defined(_WIN32)
    return _msize(raw) - delta;
#else
    (void)raw; (void)delta;
    return 0;
#endif
}

static inline void witty_memfill(void *p, int val, size_t n) {
    if (p && n) memset(p, val, n);
}

static inline void witty_memcpy(void * WITTY_ALLOC_RESTRICT dst, const void * WITTY_ALLOC_RESTRICT src, size_t n) {
    if (dst && src && n) memcpy(dst, src, n);
}

/* Decommits OS pages strictly inside [ptr + page, align_down(ptr + len, page))
 * so an intrusive free-list header at ptr[0..8) remains intact while physical
 * memory for large pooled pages is returned to the OS kernel. */
static size_t witty_decommit_interior_pages(void *ptr, size_t len) {
#if (defined(__linux__) || defined(__APPLE__) || defined(__FreeBSD__)) && !defined(__EMSCRIPTEN__)
    if (!ptr || len == 0) return 0;
    long raw_page = sysconf(_SC_PAGESIZE);
    if (raw_page <= 0) return 0;
    size_t page = (size_t)raw_page;
    if (len <= page) return 0;
    uintptr_t start = ((uintptr_t)ptr + page + page - 1) & ~(page - 1);
    uintptr_t end = ((uintptr_t)ptr + len) & ~(page - 1);
    if (end <= start) return 0;
    size_t decommit_len = end - start;
#ifdef __linux__
    if (madvise((void *)start, decommit_len, MADV_DONTNEED) == 0) {
        return decommit_len;
    }
#elif defined(__APPLE__) && defined(MADV_FREE_REUSABLE)
    if (madvise((void *)start, decommit_len, MADV_FREE_REUSABLE) == 0) {
        return decommit_len;
    }
#elif defined(__APPLE__) && defined(MADV_FREE)
    if (madvise((void *)start, decommit_len, MADV_FREE) == 0) {
        return decommit_len;
    }
#else
    if (madvise((void *)start, decommit_len, MADV_DONTNEED) == 0) {
        return decommit_len;
    }
#endif
    return 0;
#else
    (void)ptr; (void)len;
    return 0;
#endif
}
#endif
