#ifndef WITTY_PAGE_POOL_ALLOCATOR_H
#define WITTY_PAGE_POOL_ALLOCATOR_H
/* Zig 0.15.2 PageAllocator POSIX map/unmap/realloc and Ghostty's
 * os/mach.zig TaggedPageAllocator. Syscalls are the platform boundary. */
#include <stdint.h>
#include <stddef.h>
#include <stdatomic.h>
static size_t witty_pool_align(size_t n,size_t a) { return (n+a-1)&~(a-1); }

typedef struct {
    uint64_t live_bytes;
    uint64_t peak_bytes;
    uint64_t decommitted_bytes;
    uint64_t map_calls;
    uint64_t unmap_calls;
    uint64_t decommit_calls;
} WittyPagePoolStats;

static _Atomic(uint64_t) witty_pp_live_bytes;
static _Atomic(uint64_t) witty_pp_peak_bytes;
static _Atomic(uint64_t) witty_pp_decommitted_bytes;
static _Atomic(uint64_t) witty_pp_map_calls;
static _Atomic(uint64_t) witty_pp_unmap_calls;
static _Atomic(uint64_t) witty_pp_decommit_calls;

static void witty_pp_record_add(size_t bytes) {
    uint64_t prev = atomic_fetch_add_explicit(&witty_pp_live_bytes, (uint64_t)bytes, memory_order_relaxed);
    uint64_t cur = prev + (uint64_t)bytes;
    uint64_t peak = atomic_load_explicit(&witty_pp_peak_bytes, memory_order_relaxed);
    while (cur > peak && !atomic_compare_exchange_weak_explicit(&witty_pp_peak_bytes, &peak, cur, memory_order_relaxed, memory_order_relaxed)) {}
}

static void witty_pp_record_sub(size_t bytes) {
    uint64_t prev = atomic_load_explicit(&witty_pp_live_bytes, memory_order_relaxed);
    while (prev >= (uint64_t)bytes && !atomic_compare_exchange_weak_explicit(&witty_pp_live_bytes, &prev, prev - (uint64_t)bytes, memory_order_relaxed, memory_order_relaxed)) {}
}

static WittyPagePoolStats witty_page_pool_get_stats(void) {
    WittyPagePoolStats s;
    s.live_bytes = atomic_load_explicit(&witty_pp_live_bytes, memory_order_relaxed);
    s.peak_bytes = atomic_load_explicit(&witty_pp_peak_bytes, memory_order_relaxed);
    s.decommitted_bytes = atomic_load_explicit(&witty_pp_decommitted_bytes, memory_order_relaxed);
    s.map_calls = atomic_load_explicit(&witty_pp_map_calls, memory_order_relaxed);
    s.unmap_calls = atomic_load_explicit(&witty_pp_unmap_calls, memory_order_relaxed);
    s.decommit_calls = atomic_load_explicit(&witty_pp_decommit_calls, memory_order_relaxed);
    return s;
}
#ifdef _WIN32
#include <windows.h>
#include <winternl.h>
#ifndef MEM_RESERVE_PLACEHOLDER
#define MEM_RESERVE_PLACEHOLDER 0x00040000
#endif
#ifndef MEM_PRESERVE_PLACEHOLDER
#define MEM_PRESERVE_PLACEHOLDER 0x00000400
#endif
NTSYSAPI NTSTATUS NTAPI NtAllocateVirtualMemory(HANDLE,PVOID *,ULONG_PTR,PSIZE_T,ULONG,ULONG);
NTSYSAPI NTSTATUS NTAPI NtFreeVirtualMemory(HANDLE,PVOID *,PSIZE_T,ULONG);
static size_t witty_page_pool_page_size(void) { SYSTEM_INFO info;GetSystemInfo(&info);return info.dwPageSize; }
static void *witty_page_pool_map(size_t n,uint8_t alignment,uint8_t tag) {
    size_t page=witty_page_pool_page_size();(void)tag;
    if(n>=SIZE_MAX-page || alignment>=sizeof(size_t)*8) return NULL;
    size_t bytes=(size_t)1<<alignment;
    void *base=NULL;SIZE_T size=n;
    NTSTATUS status=NtAllocateVirtualMemory(GetCurrentProcess(),&base,0,&size,MEM_COMMIT|MEM_RESERVE,PAGE_READWRITE);
    if(status==0 && ((uintptr_t)base&(bytes-1))==0) {
        witty_pp_record_add(witty_pool_align(n,page));
        atomic_fetch_add_explicit(&witty_pp_map_calls,1,memory_order_relaxed);
        return base;
    }
    if(status==0) { SIZE_T zero=0;NtFreeVirtualMemory(GetCurrentProcess(),&base,&zero,MEM_RELEASE); }
    size_t overalloc=n+bytes-page,aligned=witty_pool_align(n,page);
    base=NULL;size=overalloc;
    status=NtAllocateVirtualMemory(GetCurrentProcess(),&base,0,&size,MEM_RESERVE|MEM_RESERVE_PLACEHOLDER,PAGE_NOACCESS);
    if(status!=0)return NULL;
    uintptr_t placeholder=(uintptr_t)base,result=witty_pool_align(placeholder,bytes);
    size_t prefix=result-placeholder;
    if(prefix) { void *prefix_base=base;SIZE_T prefix_len=prefix;NtFreeVirtualMemory(GetCurrentProcess(),&prefix_base,&prefix_len,MEM_RELEASE|MEM_PRESERVE_PLACEHOLDER); }
    uintptr_t suffix_start=result+aligned;size_t suffix=placeholder+overalloc-suffix_start;
    if(suffix) { void *suffix_base=(void *)suffix_start;SIZE_T suffix_len=suffix;NtFreeVirtualMemory(GetCurrentProcess(),&suffix_base,&suffix_len,MEM_RELEASE|MEM_PRESERVE_PLACEHOLDER); }
    base=(void *)result;size=aligned;
    status=NtAllocateVirtualMemory(GetCurrentProcess(),&base,0,&size,MEM_COMMIT|MEM_PRESERVE_PLACEHOLDER,PAGE_READWRITE);
    if(status==0) {
        witty_pp_record_add(aligned);
        atomic_fetch_add_explicit(&witty_pp_map_calls,1,memory_order_relaxed);
        return base;
    }
    base=(void *)result;size=aligned;NtFreeVirtualMemory(GetCurrentProcess(),&base,&size,MEM_RELEASE);return NULL;
}
static void witty_page_pool_unmap(void *memory,size_t length) {
    size_t page=witty_page_pool_page_size();
    SIZE_T zero=0;NtFreeVirtualMemory(GetCurrentProcess(),&memory,&zero,MEM_RELEASE);
    witty_pp_record_sub(witty_pool_align(length,page));
    atomic_fetch_add_explicit(&witty_pp_unmap_calls,1,memory_order_relaxed);
}
static size_t witty_page_pool_decommit(void *memory,size_t length) {
    if (!memory || length == 0) return 0;
    size_t page=witty_page_pool_page_size();
    uintptr_t start=witty_pool_align((uintptr_t)memory,page);
    uintptr_t end=((uintptr_t)memory+length)&~(page-1);
    if (end <= start) return 0;
    void *decommit=(void *)start;
    SIZE_T size=end-start;
    if (NtAllocateVirtualMemory(GetCurrentProcess(),&decommit,0,&size,MEM_RESET,PAGE_NOACCESS)==0) {
        atomic_fetch_add_explicit(&witty_pp_decommitted_bytes,(uint64_t)(end-start),memory_order_relaxed);
        atomic_fetch_add_explicit(&witty_pp_decommit_calls,1,memory_order_relaxed);
        return end-start;
    }
    return 0;
}
static void *witty_page_pool_realloc(void *memory,size_t old,size_t length,int may_move) {
    size_t page=witty_page_pool_page_size(),wanted=witty_pool_align(length,page),previous=witty_pool_align(old,page);(void)may_move;
    if(length<=old) {
        uintptr_t end=(uintptr_t)memory+old,new_end=witty_pool_align((uintptr_t)memory+length,page);
        if(end>new_end) { void *decommit=(void *)new_end;SIZE_T size=end-new_end;NtAllocateVirtualMemory(GetCurrentProcess(),&decommit,0,&size,MEM_RESET,PAGE_NOACCESS); }
        return memory;
    }
    return wanted<=previous?memory:NULL;
}
#elif defined(__EMSCRIPTEN__)
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#if !defined(__EMSCRIPTEN_major__) && !defined(_GNU_SOURCE) && (!defined(_POSIX_C_SOURCE) || _POSIX_C_SOURCE < 200112L)
int posix_memalign(void **memptr, size_t alignment, size_t size);
#endif
static size_t witty_page_pool_page_size(void) {
    long sc = sysconf(_SC_PAGESIZE);
    return sc > 0 ? (size_t)sc : 65536;
}
static void *witty_page_pool_map(size_t n, uint8_t alignment, uint8_t tag) {
    (void)tag;
    if (n == 0 || alignment >= sizeof(size_t) * 8) return NULL;
    size_t page = witty_page_pool_page_size();
    if (n >= SIZE_MAX - page) return NULL;
    size_t req_align = (size_t)1 << alignment;
    size_t align = req_align > sizeof(void *) ? req_align : sizeof(void *);
    void *ptr = NULL;
    if (posix_memalign(&ptr, align, n) != 0 || !ptr) return NULL;
    memset(ptr, 0, n);
    witty_pp_record_add(witty_pool_align(n, page));
    atomic_fetch_add_explicit(&witty_pp_map_calls, 1, memory_order_relaxed);
    return ptr;
}
static void witty_page_pool_unmap(void *memory, size_t length) {
    if (!memory) return;
    size_t page = witty_page_pool_page_size();
    free(memory);
    witty_pp_record_sub(witty_pool_align(length, page));
    atomic_fetch_add_explicit(&witty_pp_unmap_calls, 1, memory_order_relaxed);
}
static size_t witty_page_pool_decommit(void *memory, size_t length) {
    (void)memory;
    (void)length;
    return 0;
}
static void *witty_page_pool_realloc(void *memory, size_t old, size_t length, int may_move) {
    (void)may_move;
    return length <= old ? memory : NULL;
}
#else
#include <sys/mman.h>
#include <unistd.h>
static _Atomic(uintptr_t) witty_page_pool_next_hint;
static void *witty_page_pool_map(size_t n,uint8_t alignment,uint8_t tag) {
    size_t page=(size_t)sysconf(_SC_PAGESIZE);
    if(n>=SIZE_MAX-page || alignment>=sizeof(size_t)*8) return NULL;
    size_t bytes=(size_t)1<<alignment, aligned=witty_pool_align(n,page);
    size_t max_drop=bytes-(bytes<page?bytes:page);
    size_t overalloc=max_drop<=aligned-n?aligned:witty_pool_align(aligned+max_drop,page);
    uintptr_t hint=atomic_load_explicit(&witty_page_pool_next_hint,memory_order_relaxed);
#ifdef __APPLE__
    int fd=tag ? (int)((uint32_t)tag<<24) : -1;
#else
    int fd=-1; (void)tag;
#endif
    void *memory=mmap((void *)hint,overalloc,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,fd,0);
    if(memory==MAP_FAILED) return NULL;
    uintptr_t result=witty_pool_align((uintptr_t)memory,bytes);
    size_t drop=result-(uintptr_t)memory;
    if(drop) munmap(memory,drop);
    size_t remaining=overalloc-drop;
    if(remaining>aligned) munmap((void *)(result+aligned),remaining-aligned);
    uintptr_t next=result+aligned;
    atomic_compare_exchange_strong_explicit(&witty_page_pool_next_hint,&hint,next,memory_order_relaxed,memory_order_relaxed);
    witty_pp_record_add(aligned);
    atomic_fetch_add_explicit(&witty_pp_map_calls,1,memory_order_relaxed);
    return (void *)result;
}
static void witty_page_pool_unmap(void *memory,size_t length) {
    size_t page=(size_t)sysconf(_SC_PAGESIZE);
    size_t aligned=witty_pool_align(length,page);
    munmap(memory,aligned);
    witty_pp_record_sub(aligned);
    atomic_fetch_add_explicit(&witty_pp_unmap_calls,1,memory_order_relaxed);
}
static size_t witty_page_pool_decommit(void *memory,size_t length) {
    if (!memory || length == 0) return 0;
    size_t page=(size_t)sysconf(_SC_PAGESIZE);
    uintptr_t start=witty_pool_align((uintptr_t)memory,page);
    uintptr_t end=((uintptr_t)memory+length)&~(page-1);
    if (end <= start) return 0;
    size_t len=end-start;
#ifdef __linux__
    int rc=madvise((void *)start,len,MADV_DONTNEED);
#elif defined(__APPLE__) && defined(MADV_FREE_REUSABLE)
    int rc=madvise((void *)start,len,MADV_FREE_REUSABLE);
#elif defined(__APPLE__) && defined(MADV_FREE)
    int rc=madvise((void *)start,len,MADV_FREE);
#else
    int rc=madvise((void *)start,len,MADV_DONTNEED);
#endif
    if (rc == 0) {
        atomic_fetch_add_explicit(&witty_pp_decommitted_bytes,(uint64_t)len,memory_order_relaxed);
        atomic_fetch_add_explicit(&witty_pp_decommit_calls,1,memory_order_relaxed);
        return len;
    }
    return 0;
}
static void *witty_page_pool_realloc(void *memory,size_t old,size_t length,int may_move) {
    size_t page=(size_t)sysconf(_SC_PAGESIZE);
    size_t wanted=witty_pool_align(length,page), previous=witty_pool_align(old,page);
    if(wanted==previous) return memory;
#ifdef __linux__
    void *result=mremap(memory,old,length,may_move?MREMAP_MAYMOVE:0);
    if (result==MAP_FAILED) return NULL;
    if (wanted > previous) witty_pp_record_add(wanted - previous);
    else witty_pp_record_sub(previous - wanted);
    return result;
#else
    (void)may_move;
    if(wanted<previous) {
        munmap((void *)((uintptr_t)memory+wanted),previous-wanted);
        witty_pp_record_sub(previous - wanted);
        return memory;
    }
    return NULL;
#endif
}
#endif
#endif
