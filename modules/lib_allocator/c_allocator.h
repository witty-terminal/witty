/* Translation of Zig 0.15.2 std.heap.CAllocator's libc operations. */
#ifndef WITTY_LIB_C_ALLOCATOR_H
#define WITTY_LIB_C_ALLOCATOR_H
#include <stdlib.h>
#include <stdint.h>
#include <stdatomic.h>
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

typedef struct {
    void *ptr;
    uint8_t untouched;
} WittyPoolFreeSlot;

typedef struct {
    size_t len;
    size_t cap;
    size_t untouched_count;
    uint64_t decommitted_bytes_total;
    uint64_t decommit_count;
    WittyPoolFreeSlot *slots;
    _Atomic(uint32_t) lock;
} WittyPoolMeta;

/* Decommits OS pages in [align_up(ptr, page), align_down(ptr + len, page)) so
 * physical memory for large pooled pages is returned immediately to the OS
 * without reserving a head page for an intrusive free-list node. */
static size_t witty_decommit_full_pages(void *ptr, size_t len) {
#if (defined(__linux__) || defined(__APPLE__) || defined(__FreeBSD__)) && !defined(__EMSCRIPTEN__)
    if (!ptr || len == 0) return 0;
    long raw_page = sysconf(_SC_PAGESIZE);
    if (raw_page <= 0) return 0;
    size_t page = (size_t)raw_page;
    uintptr_t start = ((uintptr_t)ptr + page - 1) & ~(page - 1);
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

static inline void *witty_pool_meta_create(void) {
    return calloc(1, sizeof(WittyPoolMeta));
}

static inline void witty_pool_meta_destroy(void *meta_ptr) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m) return;
    free(m->slots);
    free(m);
}

static inline void witty_pool_lock(void *meta_ptr) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m) return;
    while (atomic_exchange_explicit(&m->lock, 1u, memory_order_acquire) != 0u) {
        while (atomic_load_explicit(&m->lock, memory_order_relaxed) != 0u) {}
    }
}

static inline void witty_pool_unlock(void *meta_ptr) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m) return;
    atomic_store_explicit(&m->lock, 0u, memory_order_release);
}

static inline int witty_pool_reserve(void *meta_ptr, size_t needed) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m) return 0;
    if (needed <= m->cap) return 1;
    size_t new_cap = m->cap == 0 ? 8u : m->cap * 2u;
    while (new_cap < needed) {
        if (new_cap > SIZE_MAX / 2u) {
            new_cap = needed;
            break;
        }
        new_cap *= 2u;
    }
    if (new_cap > SIZE_MAX / sizeof(WittyPoolFreeSlot)) return 0;
    void *new_slots = realloc(m->slots, new_cap * sizeof(WittyPoolFreeSlot));
    if (!new_slots) return 0;
    m->slots = (WittyPoolFreeSlot *)new_slots;
    m->cap = new_cap;
    return 1;
}

static inline void witty_pool_push(void *meta_ptr, void *ptr, uint8_t untouched) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m || m->len >= m->cap) return;
    m->slots[m->len].ptr = ptr;
    m->slots[m->len].untouched = untouched;
    m->len++;
    if (untouched) m->untouched_count++;
}

static inline void *witty_pool_pop(void *meta_ptr) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m || m->len == 0) return NULL;
    m->len--;
    WittyPoolFreeSlot slot = m->slots[m->len];
    if (slot.untouched && m->untouched_count > 0) m->untouched_count--;
    return slot.ptr;
}

static inline size_t witty_pool_destroy_slot(void *meta_ptr, void *ptr, size_t item_size,
    int can_decommit, size_t hot_free_cap) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m) return 0;
    size_t dec = 0;
    if (can_decommit && m->len >= hot_free_cap) {
        dec = witty_decommit_full_pages(ptr, item_size);
        if (dec > 0) {
            m->decommitted_bytes_total += (uint64_t)dec;
            m->decommit_count++;
        }
    }
    witty_pool_push(m, ptr, dec > 0 ? 1u : 0u);
    return dec;
}

static inline size_t witty_pool_trim(void *meta_ptr, size_t max_hot_free, size_t item_size) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m || m->len <= max_hot_free) return 0;
    size_t newly = 0;
    size_t cold_end = m->len - max_hot_free;
    for (size_t i = 0; i < cold_end; ++i) {
        if (m->slots[i].untouched) continue;
        size_t dec = witty_decommit_full_pages(m->slots[i].ptr, item_size);
        if (dec > 0) {
            m->slots[i].untouched = 1;
            m->untouched_count++;
            m->decommitted_bytes_total += (uint64_t)dec;
            m->decommit_count++;
            newly += dec;
        }
    }
    return newly;
}

static inline void witty_pool_reset(void *meta_ptr, int free_slots_buf) {
    WittyPoolMeta *m = (WittyPoolMeta *)meta_ptr;
    if (!m) return;
    m->len = 0;
    m->untouched_count = 0;
    if (free_slots_buf) {
        free(m->slots);
        m->slots = NULL;
        m->cap = 0;
    }
}

static inline size_t witty_pool_get_untouched_count(const void *meta_ptr) {
    const WittyPoolMeta *m = (const WittyPoolMeta *)meta_ptr;
    return m ? m->untouched_count : 0;
}

static inline uint64_t witty_pool_get_decommitted_bytes(const void *meta_ptr) {
    const WittyPoolMeta *m = (const WittyPoolMeta *)meta_ptr;
    return m ? m->decommitted_bytes_total : 0;
}

static inline uint64_t witty_pool_get_decommit_count(const void *meta_ptr) {
    const WittyPoolMeta *m = (const WittyPoolMeta *)meta_ptr;
    return m ? m->decommit_count : 0;
}

/* Decommits OS pages strictly inside [ptr + page, align_down(ptr + len, page)). */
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
