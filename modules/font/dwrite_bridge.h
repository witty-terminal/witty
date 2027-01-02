#ifndef WITTY_FONT_DWRITE_BRIDGE_H
#define WITTY_FONT_DWRITE_BRIDGE_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>
#include <stdint.h>

// Minimal C-ABI DirectWrite loader using dynamic dwrite.dll resolution so
// MinGW x86_64 and aarch64 builds require no extra import libraries.
typedef HRESULT(WINAPI *witty_dwrite_create_factory_fn)(int factory_type, const GUID *iid, void **factory);

static const GUID witty_iid_idwrite_factory = {
	0xb859ee5a, 0xd838, 0x4b5b, {0xa2, 0xe8, 0x1a, 0xdc, 0x7d, 0x93, 0xdb, 0x48}
};

typedef struct witty_dwrite_vtbl_head {
	HRESULT(STDMETHODCALLTYPE *QueryInterface)(void *This, const GUID *riid, void **ppvObject);
	ULONG(STDMETHODCALLTYPE *AddRef)(void *This);
	ULONG(STDMETHODCALLTYPE *Release)(void *This);
} witty_dwrite_vtbl_head;

typedef struct witty_dwrite_com_obj {
	const witty_dwrite_vtbl_head *lpVtbl;
} witty_dwrite_com_obj;

static inline int witty_dwrite_is_available(void) {
	HMODULE mod = LoadLibraryW(L"dwrite.dll");
	if (!mod) {
		return 0;
	}
	int ok = GetProcAddress(mod, "DWriteCreateFactory") != NULL ? 1 : 0;
	FreeLibrary(mod);
	return ok;
}

static inline void *witty_dwrite_factory_create(void) {
	HMODULE mod = LoadLibraryW(L"dwrite.dll");
	if (!mod) {
		return NULL;
	}
	witty_dwrite_create_factory_fn create_fn =
		(witty_dwrite_create_factory_fn)(void *)GetProcAddress(mod, "DWriteCreateFactory");
	if (!create_fn) {
		FreeLibrary(mod);
		return NULL;
	}
	void *factory = NULL;
	// DWRITE_FACTORY_TYPE_SHARED = 0
	if (FAILED(create_fn(0, &witty_iid_idwrite_factory, &factory))) {
		FreeLibrary(mod);
		return NULL;
	}
	return factory;
}

static inline void witty_dwrite_release(void *obj_ptr) {
	if (!obj_ptr) {
		return;
	}
	witty_dwrite_com_obj *obj = (witty_dwrite_com_obj *)obj_ptr;
	obj->lpVtbl->Release(obj_ptr);
}

#endif
#endif

#endif
