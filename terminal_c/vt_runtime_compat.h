#ifndef WITTY_VT_RUNTIME_COMPAT_H
#define WITTY_VT_RUNTIME_COMPAT_H

#if defined(CUSTOM_DEFINE_ghostty_lib) && !defined(__wasm__) && !defined(_WIN32)
#include <dlfcn.h>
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
typedef struct {
	void *mem_base;
	void *reg_base;
	void *reserved[2];
} WittyVtGcStackBase;

typedef void (*WittyVtGcAllowFn)(void);
typedef int (*WittyVtGcIsRegFn)(void);
typedef int (*WittyVtGcGetBaseFn)(WittyVtGcStackBase *);
typedef int (*WittyVtGcRegFn)(const WittyVtGcStackBase *);
typedef int (*WittyVtGcUnregFn)(void);

static pthread_once_t witty_vt_gc_key_once = PTHREAD_ONCE_INIT;
static pthread_key_t witty_vt_gc_cleanup_key;
static __thread int witty_vt_gc_thread_checked = 0;
static WittyVtGcIsRegFn witty_vt_gc_is_registered = NULL;
static WittyVtGcGetBaseFn witty_vt_gc_get_stack_base = NULL;
static WittyVtGcRegFn witty_vt_gc_register = NULL;
static WittyVtGcUnregFn witty_vt_gc_unregister = NULL;

static void witty_vt_gc_thread_cleanup(void *arg) {
	(void)arg;
	if (witty_vt_gc_is_registered && witty_vt_gc_unregister && witty_vt_gc_is_registered()) {
		witty_vt_gc_unregister();
	}
}

static void witty_vt_gc_key_init(void) {
	pthread_key_create(&witty_vt_gc_cleanup_key, witty_vt_gc_thread_cleanup);
	Dl_info info;
	void *handle = NULL;
	if (dladdr((const void *)&witty_vt_gc_key_init, &info) && info.dli_fname) {
		handle = dlopen(info.dli_fname, RTLD_LAZY | RTLD_NOLOAD);
	}
	void *lookup = handle ? handle : RTLD_DEFAULT;
	WittyVtGcAllowFn allow_fn = (WittyVtGcAllowFn)dlsym(lookup, "GC_allow_register_threads");
	witty_vt_gc_is_registered = (WittyVtGcIsRegFn)dlsym(lookup, "GC_thread_is_registered");
	witty_vt_gc_get_stack_base = (WittyVtGcGetBaseFn)dlsym(lookup, "GC_get_stack_base");
	witty_vt_gc_register = (WittyVtGcRegFn)dlsym(lookup, "GC_register_my_thread");
	witty_vt_gc_unregister = (WittyVtGcUnregFn)dlsym(lookup, "GC_unregister_my_thread");
	if (handle) {
		dlclose(handle);
	}
	if (allow_fn) {
		allow_fn();
	}
}

static inline void witty_vt_ensure_gc_thread(void) {
	if (witty_vt_gc_thread_checked) {
		return;
	}
	witty_vt_gc_thread_checked = 1;
	pthread_once(&witty_vt_gc_key_once, witty_vt_gc_key_init);
	if (witty_vt_gc_is_registered && witty_vt_gc_get_stack_base && witty_vt_gc_register) {
		if (!witty_vt_gc_is_registered()) {
			WittyVtGcStackBase sb;
			memset(&sb, 0, sizeof(sb));
			if (witty_vt_gc_get_stack_base(&sb) == 0) {
				if (witty_vt_gc_register(&sb) == 0) {
					pthread_setspecific(witty_vt_gc_cleanup_key, (void *)(uintptr_t)1);
				}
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
