#ifndef WITTY_A11Y_UIA_WINDOWS_H
#define WITTY_A11Y_UIA_WINDOWS_H

#ifdef _WIN32
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <windows.h>
#include <stdint.h>

#ifndef UIA_Text_TextChangedEventId
#define UIA_Text_TextChangedEventId 20015
#endif
#ifndef UIA_Text_TextSelectionChangedEventId
#define UIA_Text_TextSelectionChangedEventId 20014
#endif

typedef HRESULT(WINAPI *witty_uia_raise_event_fn)(void *, int);
typedef int(WINAPI *witty_uia_clients_listening_fn)(void);

typedef struct witty_uia_runtime {
	HMODULE module;
	witty_uia_raise_event_fn raise_event;
	witty_uia_clients_listening_fn clients_listening;
} witty_uia_runtime;

static witty_uia_runtime witty_uia_rt = {0};

static inline void witty_uia_ensure_loaded(void) {
	if (witty_uia_rt.module) {
		return;
	}
	witty_uia_rt.module = LoadLibraryW(L"uiautomationcore.dll");
	if (!witty_uia_rt.module) {
		return;
	}
	witty_uia_rt.raise_event =
		(witty_uia_raise_event_fn)(void *)GetProcAddress(witty_uia_rt.module,
			"UiaRaiseAutomationEvent");
	witty_uia_rt.clients_listening =
		(witty_uia_clients_listening_fn)(void *)GetProcAddress(witty_uia_rt.module,
			"UiaClientsAreListening");
}

static inline int witty_uia_clients_are_listening(void) {
	witty_uia_ensure_loaded();
	if (!witty_uia_rt.clients_listening) {
		return 0;
	}
	return witty_uia_rt.clients_listening() ? 1 : 0;
}

static inline void witty_uia_raise_text_event(void *provider, int event_id) {
	if (!provider) {
		return;
	}
	witty_uia_ensure_loaded();
	if (witty_uia_rt.raise_event) {
		witty_uia_rt.raise_event(provider, event_id);
	}
}

static inline int witty_win_prefers_reduced_motion(void) {
	BOOL animations_enabled = TRUE;
	if (!SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animations_enabled, 0)) {
		return 0;
	}
	return animations_enabled ? 0 : 1;
}

static inline int witty_win_prefers_high_contrast(void) {
	HIGHCONTRASTW hc;
	ZeroMemory(&hc, sizeof(hc));
	hc.cbSize = sizeof(hc);
	if (!SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(hc), &hc, 0)) {
		return 0;
	}
	return (hc.dwFlags & HCF_HIGHCONTRASTON) ? 1 : 0;
}

#endif
#endif

#endif
