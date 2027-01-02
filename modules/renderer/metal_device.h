#ifndef WITTY_METAL_DEVICE_H
#define WITTY_METAL_DEVICE_H

#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct witty_metal_builtin_pipelines {
	bool ready;
	void* bg_color;
	void* cell_bg;
	void* cell_text;
	void* image;
	void* bg_image;
} witty_metal_builtin_pipelines;

typedef struct witty_metal_shared_device_state {
	void* device;
	void* queue;
	void* library;
	witty_metal_builtin_pipelines pipelines_bgra8;
	witty_metal_builtin_pipelines pipelines_bgra8_srgb;
	int32_t surface_count;
	int32_t library_loads;
	int32_t pipeline_builds;
	bool warmup_started;
} witty_metal_shared_device_state;

static pthread_mutex_t witty_metal_device_mutex = PTHREAD_MUTEX_INITIALIZER;
static witty_metal_shared_device_state witty_metal_shared_state = {0};

static inline void witty_metal_device_lock(void) {
	pthread_mutex_lock(&witty_metal_device_mutex);
}

static inline void witty_metal_device_unlock(void) {
	pthread_mutex_unlock(&witty_metal_device_mutex);
}

static inline witty_metal_shared_device_state* witty_metal_device_state(void) {
	return &witty_metal_shared_state;
}

#endif

#endif
