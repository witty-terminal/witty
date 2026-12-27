#ifndef WITTY_VT_RUNTIME_COMPAT_H
#define WITTY_VT_RUNTIME_COMPAT_H

#if defined(CUSTOM_DEFINE_ghostty_lib) && !defined(__wasm__) && !defined(_WIN32)
#include <pthread.h>
#include <stdint.h>
#include <string.h>

#if defined(__GNUC__) || defined(__clang__)
#define WITTY_VT_WEAK_HIDDEN __attribute__((weak, visibility("hidden")))
#else
#define WITTY_VT_WEAK_HIDDEN
#endif

/*
 * Provide weak hidden fallback definitions for V's sync TLS helpers so that
 * libwitty-vt.so remains 100% self-contained when linked from a single object
 * (-is_o) without vlib/sync/thread_helper.o, while allowing strong symbols
 * from thread_helper.o to override cleanly if linked.
 */
static inline pthread_key_t witty_vt_sync_tls_native_key(const void *storage) {
	uint64_t value = 0;
	memcpy(&value, storage, sizeof(value));
	return (pthread_key_t)value;
}

WITTY_VT_WEAK_HIDDEN int v_sync_tls_create(void *storage) {
	pthread_key_t key;
	int result = pthread_key_create(&key, NULL);
	if (result == 0) {
		uint64_t value = (uint64_t)key;
		memcpy(storage, &value, sizeof(value));
	}
	return result;
}

WITTY_VT_WEAK_HIDDEN int v_sync_tls_delete(const void *storage) {
	return pthread_key_delete(witty_vt_sync_tls_native_key(storage));
}

WITTY_VT_WEAK_HIDDEN int v_sync_tls_set(const void *storage, const void *value) {
	return pthread_setspecific(witty_vt_sync_tls_native_key(storage), value);
}

WITTY_VT_WEAK_HIDDEN void *v_sync_tls_get(const void *storage) {
	return pthread_getspecific(witty_vt_sync_tls_native_key(storage));
}

#if defined(_VGCBOEHM) || defined(CUSTOM_DEFINE_gcboehm)
#if !defined(GC_H)
struct GC_stack_base {
	void *mem_base;
#if defined(__e2k__) || defined(__ia64) || defined(__ia64__) || defined(_M_IA64)
	void *reg_base;
#endif
};
extern int GC_get_stack_base(struct GC_stack_base *);
#endif
#if !defined(GC_H) || !defined(GC_THREADS)
extern void GC_allow_register_threads(void);
extern int GC_register_my_thread(const struct GC_stack_base *);
extern int GC_thread_is_registered(void);
extern int GC_unregister_my_thread(void);
#endif

static pthread_once_t witty_vt_gc_key_once = PTHREAD_ONCE_INIT;
static pthread_key_t witty_vt_gc_cleanup_key;
static __thread int witty_vt_gc_thread_checked = 0;

static void witty_vt_gc_thread_cleanup(void *arg) {
	(void)arg;
	if (GC_thread_is_registered()) {
		GC_unregister_my_thread();
	}
}

static void witty_vt_gc_key_init(void) {
	pthread_key_create(&witty_vt_gc_cleanup_key, witty_vt_gc_thread_cleanup);
	GC_allow_register_threads();
}

static inline void witty_vt_ensure_gc_thread(void) {
	if (witty_vt_gc_thread_checked) {
		return;
	}
	witty_vt_gc_thread_checked = 1;
	pthread_once(&witty_vt_gc_key_once, witty_vt_gc_key_init);
	if (!GC_thread_is_registered()) {
		struct {
			struct GC_stack_base sb;
			void *pad[4];
		} storage;
		memset(&storage, 0, sizeof(storage));
		if (GC_get_stack_base(&storage.sb) == 0) {
			if (GC_register_my_thread(&storage.sb) == 0) {
				pthread_setspecific(witty_vt_gc_cleanup_key, (void *)(uintptr_t)1);
			}
		}
	}
}
#else
static inline void witty_vt_ensure_gc_thread(void) {}
#endif

extern uint32_t witty_vt_abi_version(void);

#if defined(__GNUC__) || defined(__clang__)
__attribute__((constructor)) static void witty_vt_library_ctor(void) {
	(void)witty_vt_abi_version();
}
#endif

#else
static inline void witty_vt_ensure_gc_thread(void) {}
#endif

#endif /* WITTY_VT_RUNTIME_COMPAT_H */
