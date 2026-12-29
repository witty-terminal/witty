#ifdef __linux__
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include "sw_wayland.h"
#include "proto/witty_proto_remap.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/eventfd.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/timerfd.h>
#include <unistd.h>
#include <wayland-client.h>

#include "proto/cursor-shape-v1-client-protocol.h"
#include "proto/fractional-scale-v1-client-protocol.h"
#include "proto/tablet-unstable-v2-client-protocol.h"
#include "proto/text-input-unstable-v3-client-protocol.h"
#include "proto/viewporter-client-protocol.h"
#include "proto/xdg-decoration-unstable-v1-client-protocol.h"
#include "proto/xdg-shell-client-protocol.h"

#include "proto/cursor-shape-v1-protocol.c"
#include "proto/fractional-scale-v1-protocol.c"
#include "proto/tablet-unstable-v2-protocol.c"
#include "proto/text-input-unstable-v3-protocol.c"
#include "proto/viewporter-protocol.c"
#include "proto/xdg-decoration-unstable-v1-protocol.c"
#include "proto/xdg-shell-protocol.c"

/* Minimal opaque xkbcommon declarations loaded via dlopen("libxkbcommon.so.0")
 * so builds never require libxkbcommon-dev headers or -lxkbcommon at link time. */
struct xkb_context;
struct xkb_keymap;
struct xkb_state;
typedef uint32_t xkb_keycode_t;
typedef uint32_t xkb_keysym_t;
typedef uint32_t xkb_mod_index_t;
typedef uint32_t xkb_mod_mask_t;
typedef uint32_t xkb_layout_index_t;

enum {
	WITTY_XKB_KEYMAP_FORMAT_TEXT_V1 = 1,
	WITTY_XKB_KEY_UP = 0,
	WITTY_XKB_KEY_DOWN = 1,
	WITTY_XKB_STATE_MODS_EFFECTIVE = (1 << 3),
	WITTY_XKB_CONSUMED_MODE_GTK = 1
};

typedef struct WittyXkbApi {
	void *lib;
	bool ready;
	struct xkb_context *(*context_new)(int flags);
	void (*context_unref)(struct xkb_context *ctx);
	struct xkb_keymap *(*keymap_new_from_string)(struct xkb_context *ctx, const char *str, int format, int flags);
	void (*keymap_unref)(struct xkb_keymap *keymap);
	xkb_mod_index_t (*keymap_mod_get_index)(struct xkb_keymap *keymap, const char *name);
	int (*keymap_key_repeats)(struct xkb_keymap *keymap, xkb_keycode_t key);
	int (*keymap_key_get_syms_by_level)(struct xkb_keymap *keymap, xkb_keycode_t key, xkb_layout_index_t layout, uint32_t level, const xkb_keysym_t **syms_out);
	struct xkb_state *(*state_new)(struct xkb_keymap *keymap);
	void (*state_unref)(struct xkb_state *state);
	int (*state_update_mask)(struct xkb_state *state, xkb_mod_mask_t depressed_mods, xkb_mod_mask_t latched_mods, xkb_mod_mask_t locked_mods, xkb_layout_index_t depressed_layout, xkb_layout_index_t latched_layout, xkb_layout_index_t locked_layout);
	xkb_keysym_t (*state_key_get_one_sym)(struct xkb_state *state, xkb_keycode_t key);
	int (*state_key_get_utf8)(struct xkb_state *state, xkb_keycode_t key, char *buffer, size_t size);
	xkb_layout_index_t (*state_key_get_layout)(struct xkb_state *state, xkb_keycode_t key);
	int (*state_mod_index_is_active)(struct xkb_state *state, xkb_mod_index_t idx, int type);
	xkb_mod_mask_t (*state_key_get_consumed_mods2)(struct xkb_state *state, xkb_keycode_t key, int mode);
	uint32_t (*keysym_to_utf32)(xkb_keysym_t keysym);
} WittyXkbApi;

static WittyXkbApi g_xkb = {0};

static bool witty_xkb_load(void) {
	if (g_xkb.ready) {
		return true;
	}
	if (!g_xkb.lib) {
		g_xkb.lib = dlopen("libxkbcommon.so.0", RTLD_LAZY | RTLD_LOCAL);
		if (!g_xkb.lib) {
			g_xkb.lib = dlopen("libxkbcommon.so", RTLD_LAZY | RTLD_LOCAL);
		}
		if (!g_xkb.lib) {
			return false;
		}
	}
	g_xkb.context_new = dlsym(g_xkb.lib, "xkb_context_new");
	g_xkb.context_unref = dlsym(g_xkb.lib, "xkb_context_unref");
	g_xkb.keymap_new_from_string = dlsym(g_xkb.lib, "xkb_keymap_new_from_string");
	g_xkb.keymap_unref = dlsym(g_xkb.lib, "xkb_keymap_unref");
	g_xkb.keymap_mod_get_index = dlsym(g_xkb.lib, "xkb_keymap_mod_get_index");
	g_xkb.keymap_key_repeats = dlsym(g_xkb.lib, "xkb_keymap_key_repeats");
	g_xkb.keymap_key_get_syms_by_level = dlsym(g_xkb.lib, "xkb_keymap_key_get_syms_by_level");
	g_xkb.state_new = dlsym(g_xkb.lib, "xkb_state_new");
	g_xkb.state_unref = dlsym(g_xkb.lib, "xkb_state_unref");
	g_xkb.state_update_mask = dlsym(g_xkb.lib, "xkb_state_update_mask");
	g_xkb.state_key_get_one_sym = dlsym(g_xkb.lib, "xkb_state_key_get_one_sym");
	g_xkb.state_key_get_utf8 = dlsym(g_xkb.lib, "xkb_state_key_get_utf8");
	g_xkb.state_key_get_layout = dlsym(g_xkb.lib, "xkb_state_key_get_layout");
	g_xkb.state_mod_index_is_active = dlsym(g_xkb.lib, "xkb_state_mod_index_is_active");
	g_xkb.state_key_get_consumed_mods2 = dlsym(g_xkb.lib, "xkb_state_key_get_consumed_mods2");
	g_xkb.keysym_to_utf32 = dlsym(g_xkb.lib, "xkb_keysym_to_utf32");

	g_xkb.ready = g_xkb.context_new && g_xkb.context_unref && g_xkb.keymap_new_from_string &&
		g_xkb.keymap_unref && g_xkb.keymap_mod_get_index && g_xkb.keymap_key_repeats &&
		g_xkb.state_new && g_xkb.state_unref && g_xkb.state_update_mask &&
		g_xkb.state_key_get_one_sym && g_xkb.state_key_get_utf8 &&
		g_xkb.state_mod_index_is_active;
	return g_xkb.ready;
}

typedef struct WittyWlShmSlot {
	struct wl_buffer *buffer;
	uint32_t *pixels;
	bool busy;
	bool needs_full_sync;
} WittyWlShmSlot;

typedef struct WittyWlOutputEntry {
	struct wl_output *output;
	uint32_t name;
	uint32_t version;
} WittyWlOutputEntry;

typedef struct WittyWlWindow {
	struct wl_display *display;
	struct wl_registry *registry;
	struct wl_compositor *compositor;
	struct wl_shm *shm;
	struct xdg_wm_base *xdg_wm_base;
	struct zxdg_decoration_manager_v1 *decoration_mgr;
	struct wp_viewporter *viewporter;
	struct wp_fractional_scale_manager_v1 *fractional_scale_mgr;
	struct wp_cursor_shape_manager_v1 *cursor_shape_mgr;
	struct zwp_text_input_manager_v3 *text_input_mgr;
	struct wl_data_device_manager *data_device_mgr;

	struct wl_seat *seat;
	struct wl_keyboard *keyboard;
	struct wl_pointer *pointer;
	struct wp_cursor_shape_device_v1 *cursor_shape_dev;
	struct zwp_text_input_v3 *text_input;
	struct wl_data_device *data_device;
	struct wl_data_offer *pending_offer;
	struct wl_data_offer *selection_offer;
	bool pending_offer_has_utf8;
	bool pending_offer_has_text;
	bool selection_offer_has_utf8;
	bool selection_offer_has_text;
	struct wl_data_source *data_source;
	char *clip_data;
	int32_t clip_len;

	struct wl_surface *surface;
	struct xdg_surface *xdg_surface;
	struct xdg_toplevel *xdg_toplevel;
	struct zxdg_toplevel_decoration_v1 *decoration;
	struct wp_viewport *viewport;
	struct wp_fractional_scale_v1 *fractional_scale;
	struct wl_callback *frame_cb;

	/* Double-buffered wl_shm memfd pool */
	int shm_fd;
	void *shm_map;
	size_t shm_map_size;
	struct wl_shm_pool *shm_pool;
	uint32_t shm_width;
	uint32_t shm_height;
	bool shm_opaque;
	WittyWlShmSlot slots[2];
	int next_slot;
	int front_slot;

	WittyWlOutputEntry *outputs;
	size_t output_count;
	size_t output_cap;

	bool configured;
	bool activated;
	bool fullscreen;
	bool maximized;
	bool closed;
	bool pointer_inside;
	bool cursor_visible;
	bool opaque_region_set;
	int32_t logical_w;
	int32_t logical_h;
	int32_t int_scale;
	double frac_scale;
	uint32_t pointer_serial;
	uint32_t seat_serial;
	uint32_t last_cursor_shape;
	uint32_t buffer_busy_resync;

	/* XKB & repeat */
	struct xkb_context *xkb_ctx;
	struct xkb_keymap *xkb_keymap;
	struct xkb_state *xkb_state;
	xkb_mod_index_t mod_shift;
	xkb_mod_index_t mod_ctrl;
	xkb_mod_index_t mod_alt;
	xkb_mod_index_t mod_super;
	xkb_mod_index_t mod_caps;
	xkb_mod_index_t mod_num;
	int repeat_timer_fd;
	int32_t repeat_rate;
	int32_t repeat_delay;
	bool repeat_active;
	uint32_t repeat_keycode;
	uint32_t repeat_xkb_code;

	/* IME pending state buffered until zwp_text_input_v3.done */
	bool ime_enabled;
	char *ime_pending_preedit;
	int32_t ime_pending_preedit_len;
	char *ime_pending_commit;
	int32_t ime_pending_commit_len;
	int32_t ime_rect_x;
	int32_t ime_rect_y;
	int32_t ime_rect_w;
	int32_t ime_rect_h;

	int wakeup_efd;
	WittyWlCallbacks cbs;
} WittyWlWindow;

int witty_wl_create_shm_fd(uint64_t size_bytes) {
	if (size_bytes == 0) {
		return -1;
	}
	int fd = memfd_create("witty-wl-shm", MFD_CLOEXEC);
	if (fd < 0) {
		char path[96];
		snprintf(path, sizeof(path), "/witty-wl-shm-%d-%u", (int)getpid(), (unsigned)rand());
		fd = shm_open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
		if (fd >= 0) {
			shm_unlink(path);
		}
	}
	if (fd < 0) {
		return -1;
	}
	if (ftruncate(fd, (off_t)size_bytes) != 0) {
		close(fd);
		return -1;
	}
	return fd;
}

void *witty_wl_shm_mmap(int fd, uint64_t size_bytes) {
	if (fd < 0 || size_bytes == 0) return NULL;
	void *p = mmap(NULL, (size_t)size_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	return p == MAP_FAILED ? NULL : p;
}

void witty_wl_shm_munmap(void *ptr, uint64_t size_bytes) {
	if (ptr && size_bytes > 0) munmap(ptr, (size_t)size_bytes);
}

void witty_wl_close_fd(int fd) {
	if (fd >= 0) close(fd);
}

void witty_wl_bgra_to_rgba(const uint32_t *bgra, uint8_t *rgba, uint64_t pixel_count) {
	for (uint64_t i = 0; i < pixel_count; ++i) {
		const uint32_t p = bgra[i];
		rgba[i * 4 + 0] = (uint8_t)((p >> 16) & 0xffu);
		rgba[i * 4 + 1] = (uint8_t)((p >> 8) & 0xffu);
		rgba[i * 4 + 2] = (uint8_t)(p & 0xffu);
		rgba[i * 4 + 3] = (uint8_t)((p >> 24) & 0xffu);
	}
}

int witty_wl_sync_shm_dirty(const uint32_t *src, uint32_t *dst, uint32_t width, uint32_t height, bool full_sync, WittyWlRect *out_rects, int max_rects) {
	if (!src || !dst || width == 0 || height == 0) {
		return 0;
	}
	if (full_sync) {
		memcpy(dst, src, (size_t)width * (size_t)height * sizeof(uint32_t));
		if (out_rects && max_rects > 0) {
			out_rects[0] = (WittyWlRect){0, 0, (int32_t)width, (int32_t)height};
			return 1;
		}
		return 1;
	}

	const size_t row_bytes = (size_t)width * sizeof(uint32_t);
	int rect_count = 0;
	bool in_band = false;
	int32_t band_y0 = 0;
	int32_t band_y1 = 0;
	int32_t band_x0 = 0;
	int32_t band_x1 = 0;

	for (uint32_t y = 0; y < height; ++y) {
		const uint32_t *srow = src + (size_t)y * (size_t)width;
		uint32_t *drow = dst + (size_t)y * (size_t)width;
		if (memcmp(srow, drow, row_bytes) == 0) {
			if (in_band && rect_count < max_rects - 1) {
				out_rects[rect_count++] = (WittyWlRect){band_x0, band_y0, band_x1 - band_x0, band_y1 - band_y0};
				in_band = false;
			}
			continue;
		}

		uint32_t x0 = 0;
		while (x0 < width && srow[x0] == drow[x0]) {
			++x0;
		}
		uint32_t x1 = width;
		while (x1 > x0 && srow[x1 - 1] == drow[x1 - 1]) {
			--x1;
		}
		if (x1 > x0) {
			memcpy(drow + x0, srow + x0, (size_t)(x1 - x0) * sizeof(uint32_t));
			if (!in_band) {
				in_band = true;
				band_x0 = (int32_t)x0;
				band_x1 = (int32_t)x1;
				band_y0 = (int32_t)y;
				band_y1 = (int32_t)(y + 1);
			} else {
				if ((int32_t)x0 < band_x0) band_x0 = (int32_t)x0;
				if ((int32_t)x1 > band_x1) band_x1 = (int32_t)x1;
				band_y1 = (int32_t)(y + 1);
			}
		}
	}

	if (in_band) {
		if (out_rects && max_rects > 0) {
			if (rect_count >= max_rects) {
				rect_count = max_rects - 1;
			}
			out_rects[rect_count++] = (WittyWlRect){band_x0, band_y0, band_x1 - band_x0, band_y1 - band_y0};
		} else {
			rect_count = 1;
		}
	}
	return rect_count;
}

static int witty_scan_dirty_rects(const uint32_t *src, const uint32_t *ref, uint32_t width, uint32_t height, WittyWlRect *out_rects, int max_rects) {
	const size_t row_bytes = (size_t)width * sizeof(uint32_t);
	int rect_count = 0;
	bool in_band = false;
	int32_t band_y0 = 0;
	int32_t band_y1 = 0;
	int32_t band_x0 = 0;
	int32_t band_x1 = 0;

	for (uint32_t y = 0; y < height; ++y) {
		const uint32_t *srow = src + (size_t)y * (size_t)width;
		const uint32_t *rrow = ref + (size_t)y * (size_t)width;
		if (memcmp(srow, rrow, row_bytes) == 0) {
			if (in_band && (!out_rects || max_rects <= 0 || rect_count < max_rects - 1)) {
				if (out_rects && max_rects > 0) {
					out_rects[rect_count] = (WittyWlRect){band_x0, band_y0, band_x1 - band_x0, band_y1 - band_y0};
				}
				++rect_count;
				in_band = false;
			}
			continue;
		}

		uint32_t x0 = 0;
		while (x0 < width && srow[x0] == rrow[x0]) {
			++x0;
		}
		uint32_t x1 = width;
		while (x1 > x0 && srow[x1 - 1] == rrow[x1 - 1]) {
			--x1;
		}
		if (x1 > x0) {
			if (!in_band) {
				in_band = true;
				band_x0 = (int32_t)x0;
				band_x1 = (int32_t)x1;
				band_y0 = (int32_t)y;
				band_y1 = (int32_t)(y + 1);
			} else {
				if ((int32_t)x0 < band_x0) band_x0 = (int32_t)x0;
				if ((int32_t)x1 > band_x1) band_x1 = (int32_t)x1;
				band_y1 = (int32_t)(y + 1);
			}
		}
	}

	if (in_band) {
		if (out_rects && max_rects > 0) {
			if (rect_count >= max_rects) {
				rect_count = max_rects - 1;
			}
			out_rects[rect_count++] = (WittyWlRect){band_x0, band_y0, band_x1 - band_x0, band_y1 - band_y0};
		} else {
			rect_count = 1;
		}
	}
	return rect_count;
}

int witty_wl_sync_shm_double_buffered(const uint32_t *src, uint32_t *dst, const uint32_t *front, uint32_t width, uint32_t height, bool dst_full_sync, WittyWlRect *out_rects, int max_rects) {
	if (!src || !dst || width == 0 || height == 0) {
		return 0;
	}
	if (!front || front == dst) {
		return witty_wl_sync_shm_dirty(src, dst, width, height, dst_full_sync, out_rects, max_rects);
	}

	int rect_count = witty_scan_dirty_rects(src, front, width, height, out_rects, max_rects);
	if (rect_count <= 0) {
		return 0;
	}

	if (dst_full_sync) {
		memcpy(dst, src, (size_t)width * (size_t)height * sizeof(uint32_t));
		return rect_count;
	}

	const size_t row_bytes = (size_t)width * sizeof(uint32_t);
	for (uint32_t y = 0; y < height; ++y) {
		const uint32_t *srow = src + (size_t)y * (size_t)width;
		uint32_t *drow = dst + (size_t)y * (size_t)width;
		if (memcmp(srow, drow, row_bytes) == 0) {
			continue;
		}
		uint32_t x0 = 0;
		while (x0 < width && srow[x0] == drow[x0]) {
			++x0;
		}
		uint32_t x1 = width;
		while (x1 > x0 && srow[x1 - 1] == drow[x1 - 1]) {
			--x1;
		}
		if (x1 > x0) {
			memcpy(drow + x0, srow + x0, (size_t)(x1 - x0) * sizeof(uint32_t));
		}
	}
	return rect_count;
}

static uint16_t witty_xkb_mods_mask(const WittyWlWindow *win) {
	if (!win->xkb_state || !g_xkb.ready) {
		return 0;
	}
	uint16_t mods = 0;
	if (win->mod_shift != UINT32_MAX && g_xkb.state_mod_index_is_active(win->xkb_state, win->mod_shift, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 1u;
	if (win->mod_ctrl != UINT32_MAX && g_xkb.state_mod_index_is_active(win->xkb_state, win->mod_ctrl, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 2u;
	if (win->mod_alt != UINT32_MAX && g_xkb.state_mod_index_is_active(win->xkb_state, win->mod_alt, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 4u;
	if (win->mod_super != UINT32_MAX && g_xkb.state_mod_index_is_active(win->xkb_state, win->mod_super, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 8u;
	if (win->mod_caps != UINT32_MAX && g_xkb.state_mod_index_is_active(win->xkb_state, win->mod_caps, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 16u;
	if (win->mod_num != UINT32_MAX && g_xkb.state_mod_index_is_active(win->xkb_state, win->mod_num, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 32u;
	return mods;
}

static void witty_stop_repeat(WittyWlWindow *win) {
	win->repeat_active = false;
	if (win->repeat_timer_fd >= 0) {
		struct itimerspec its = {0};
		timerfd_settime(win->repeat_timer_fd, 0, &its, NULL);
	}
}

static void witty_start_repeat(WittyWlWindow *win, uint32_t keycode, uint32_t xkb_code) {
	if (win->repeat_timer_fd < 0 || win->repeat_rate <= 0) {
		return;
	}
	win->repeat_active = true;
	win->repeat_keycode = keycode;
	win->repeat_xkb_code = xkb_code;
	int64_t interval_ns = 1000000000LL / (int64_t)win->repeat_rate;
	int64_t delay_ns = (int64_t)(win->repeat_delay > 0 ? win->repeat_delay : 400) * 1000000LL;
	struct itimerspec its = {0};
	its.it_value.tv_sec = delay_ns / 1000000000LL;
	its.it_value.tv_nsec = delay_ns % 1000000000LL;
	its.it_interval.tv_sec = interval_ns / 1000000000LL;
	its.it_interval.tv_nsec = interval_ns % 1000000000LL;
	timerfd_settime(win->repeat_timer_fd, 0, &its, NULL);
}

static void witty_dispatch_xkb_key(WittyWlWindow *win, uint32_t keycode, uint32_t xkb_code, uint32_t state, bool is_repeat) {
	if (!win->cbs.on_key || !win->xkb_state || !win->xkb_keymap || !g_xkb.ready) {
		return;
	}
	xkb_keysym_t keysym = g_xkb.state_key_get_one_sym(win->xkb_state, xkb_code);
	char utf8[64];
	int utf8_len = 0;
	if (state == WITTY_XKB_KEY_DOWN) {
		utf8_len = g_xkb.state_key_get_utf8(win->xkb_state, xkb_code, utf8, sizeof(utf8));
		if (utf8_len < 0) utf8_len = 0;
		if (utf8_len >= (int)sizeof(utf8)) utf8_len = (int)sizeof(utf8) - 1;
		utf8[utf8_len] = '\0';
	} else {
		utf8[0] = '\0';
	}

	uint16_t mods = witty_xkb_mods_mask(win);
	uint16_t consumed = 0;
	if (g_xkb.state_key_get_consumed_mods2 && utf8_len > 0) {
		xkb_mod_mask_t cm = g_xkb.state_key_get_consumed_mods2(win->xkb_state, xkb_code, WITTY_XKB_CONSUMED_MODE_GTK);
		if (win->mod_shift != UINT32_MAX && (cm & (1u << win->mod_shift))) consumed |= 1u;
		if (win->mod_ctrl != UINT32_MAX && (cm & (1u << win->mod_ctrl))) consumed |= 2u;
		if (win->mod_alt != UINT32_MAX && (cm & (1u << win->mod_alt))) consumed |= 4u;
		if (win->mod_super != UINT32_MAX && (cm & (1u << win->mod_super))) consumed |= 8u;
	}

	uint32_t unshifted_cp = 0;
	if (g_xkb.state_key_get_layout && g_xkb.keymap_key_get_syms_by_level && g_xkb.keysym_to_utf32) {
		xkb_layout_index_t layout = g_xkb.state_key_get_layout(win->xkb_state, xkb_code);
		const xkb_keysym_t *syms = NULL;
		if (g_xkb.keymap_key_get_syms_by_level(win->xkb_keymap, xkb_code, layout, 0, &syms) > 0 && syms) {
			unshifted_cp = g_xkb.keysym_to_utf32(syms[0]);
		}
	}
	if (unshifted_cp == 0 && g_xkb.keysym_to_utf32) {
		unshifted_cp = g_xkb.keysym_to_utf32(keysym);
	}

	win->cbs.on_key(win->cbs.user_data, keysym, keycode, state, mods, consumed, unshifted_cp, utf8, utf8_len, is_repeat);
}

/* --- wl_buffer listener --- */
static void wl_buffer_handle_release(void *data, struct wl_buffer *buffer) {
	(void)buffer;
	WittyWlShmSlot *slot = (WittyWlShmSlot *)data;
	if (slot) {
		slot->busy = false;
	}
}

static const struct wl_buffer_listener witty_wl_buffer_listener = {
	.release = wl_buffer_handle_release,
};

/* --- wl_callback frame listener --- */
static void wl_frame_handle_done(void *data, struct wl_callback *cb, uint32_t time_ms) {
	(void)time_ms;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->frame_cb == cb) {
		win->frame_cb = NULL;
	}
	wl_callback_destroy(cb);
	if (win->cbs.on_frame_done) {
		win->cbs.on_frame_done(win->cbs.user_data);
	}
}

static const struct wl_callback_listener witty_wl_frame_listener = {
	.done = wl_frame_handle_done,
};

/* --- wl_shm --- */
static void witty_destroy_shm(WittyWlWindow *win) {
	for (int i = 0; i < 2; ++i) {
		if (win->slots[i].buffer) {
			wl_proxy_set_user_data((struct wl_proxy *)win->slots[i].buffer, NULL);
			wl_buffer_destroy(win->slots[i].buffer);
			win->slots[i].buffer = NULL;
		}
		win->slots[i].pixels = NULL;
		win->slots[i].busy = false;
		win->slots[i].needs_full_sync = true;
	}
	if (win->shm_pool) {
		wl_shm_pool_destroy(win->shm_pool);
		win->shm_pool = NULL;
	}
	if (win->shm_map && win->shm_map != MAP_FAILED) {
		munmap(win->shm_map, win->shm_map_size);
		win->shm_map = NULL;
	}
	win->shm_map_size = 0;
	if (win->shm_fd >= 0) {
		close(win->shm_fd);
		win->shm_fd = -1;
	}
	win->shm_width = 0;
	win->shm_height = 0;
	win->next_slot = 0;
	win->front_slot = -1;
}

static bool witty_ensure_shm(WittyWlWindow *win, uint32_t width, uint32_t height, bool opaque) {
	if (!win->shm || width == 0 || height == 0) {
		return false;
	}
	if (win->shm_pool && win->shm_width == width && win->shm_height == height && win->shm_opaque == opaque) {
		return true;
	}
	witty_destroy_shm(win);

	size_t stride = (size_t)width * sizeof(uint32_t);
	size_t slot_bytes = stride * (size_t)height;
	size_t total_bytes = slot_bytes * 2;
	int fd = witty_wl_create_shm_fd(total_bytes);
	if (fd < 0) {
		return false;
	}
	void *map = mmap(NULL, total_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (map == MAP_FAILED) {
		close(fd);
		return false;
	}
	struct wl_shm_pool *pool = wl_shm_create_pool(win->shm, fd, (int32_t)total_bytes);
	if (!pool) {
		munmap(map, total_bytes);
		close(fd);
		return false;
	}
	uint32_t fmt = opaque ? WL_SHM_FORMAT_XRGB8888 : WL_SHM_FORMAT_ARGB8888;
	for (int i = 0; i < 2; ++i) {
		win->slots[i].buffer = wl_shm_pool_create_buffer(pool, (int32_t)((size_t)i * slot_bytes), (int32_t)width, (int32_t)height, (int32_t)stride, fmt);
		if (!win->slots[i].buffer) {
			witty_destroy_shm(win);
			return false;
		}
		wl_buffer_add_listener(win->slots[i].buffer, &witty_wl_buffer_listener, &win->slots[i]);
		win->slots[i].pixels = (uint32_t *)((uint8_t *)map + (size_t)i * slot_bytes);
		win->slots[i].busy = false;
		win->slots[i].needs_full_sync = true;
	}
	win->shm_fd = fd;
	win->shm_map = map;
	win->shm_map_size = total_bytes;
	win->shm_pool = pool;
	win->shm_width = width;
	win->shm_height = height;
	win->shm_opaque = opaque;
	win->next_slot = 0;
	win->front_slot = -1;
	return true;
}

/* --- wl_output listener --- */
static void wl_output_handle_geometry(void *data, struct wl_output *output, int32_t x, int32_t y, int32_t pw, int32_t ph, int32_t subpixel, const char *make, const char *model, int32_t transform) {
	(void)data; (void)output; (void)x; (void)y; (void)pw; (void)ph; (void)subpixel; (void)make; (void)model; (void)transform;
}
static void wl_output_handle_mode(void *data, struct wl_output *output, uint32_t flags, int32_t width, int32_t height, int32_t refresh) {
	(void)output; (void)width; (void)height;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if ((flags & WL_OUTPUT_MODE_CURRENT) && refresh > 0 && win->cbs.on_output_refresh) {
		win->cbs.on_output_refresh(win->cbs.user_data, refresh);
	}
}
static void wl_output_handle_done(void *data, struct wl_output *output) {
	(void)data; (void)output;
}
static void wl_output_handle_scale(void *data, struct wl_output *output, int32_t factor) {
	(void)output;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (factor > 0) {
		win->int_scale = factor;
		if (!win->fractional_scale && win->cbs.on_scale) {
			win->cbs.on_scale(win->cbs.user_data, (double)factor);
		}
	}
}
static void wl_output_handle_name(void *data, struct wl_output *output, const char *name) {
	(void)data; (void)output; (void)name;
}
static void wl_output_handle_description(void *data, struct wl_output *output, const char *desc) {
	(void)data; (void)output; (void)desc;
}

static const struct wl_output_listener witty_wl_output_listener = {
	.geometry = wl_output_handle_geometry,
	.mode = wl_output_handle_mode,
	.done = wl_output_handle_done,
	.scale = wl_output_handle_scale,
	.name = wl_output_handle_name,
	.description = wl_output_handle_description,
};

/* --- xdg_wm_base, xdg_surface, xdg_toplevel --- */
static void xdg_wm_base_handle_ping(void *data, struct xdg_wm_base *wm_base, uint32_t serial) {
	(void)data;
	xdg_wm_base_pong(wm_base, serial);
}

static const struct xdg_wm_base_listener witty_xdg_wm_base_listener = {
	.ping = xdg_wm_base_handle_ping,
};

static void xdg_surface_handle_configure(void *data, struct xdg_surface *xdg_surface, uint32_t serial) {
	WittyWlWindow *win = (WittyWlWindow *)data;
	xdg_surface_ack_configure(xdg_surface, serial);
	win->configured = true;
	if (win->cbs.on_configure) {
		win->cbs.on_configure(win->cbs.user_data, win->logical_w, win->logical_h, win->activated, win->fullscreen, win->maximized);
	}
}

static const struct xdg_surface_listener witty_xdg_surface_listener = {
	.configure = xdg_surface_handle_configure,
};

static void xdg_toplevel_handle_configure(void *data, struct xdg_toplevel *toplevel, int32_t width, int32_t height, struct wl_array *states) {
	(void)toplevel;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (width > 0) win->logical_w = width;
	if (height > 0) win->logical_h = height;
	bool activated = false;
	bool fullscreen = false;
	bool maximized = false;
	uint32_t *st;
	wl_array_for_each(st, states) {
		if (*st == XDG_TOPLEVEL_STATE_ACTIVATED) activated = true;
		if (*st == XDG_TOPLEVEL_STATE_FULLSCREEN) fullscreen = true;
		if (*st == XDG_TOPLEVEL_STATE_MAXIMIZED) maximized = true;
	}
	win->activated = activated;
	win->fullscreen = fullscreen;
	win->maximized = maximized;
}

static void xdg_toplevel_handle_close(void *data, struct xdg_toplevel *toplevel) {
	(void)toplevel;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->closed = true;
	if (win->cbs.on_close) {
		win->cbs.on_close(win->cbs.user_data);
	}
}

static void xdg_toplevel_handle_configure_bounds(void *data, struct xdg_toplevel *toplevel, int32_t width, int32_t height) {
	(void)data; (void)toplevel; (void)width; (void)height;
}

static void xdg_toplevel_handle_wm_capabilities(void *data, struct xdg_toplevel *toplevel, struct wl_array *caps) {
	(void)data; (void)toplevel; (void)caps;
}

static const struct xdg_toplevel_listener witty_xdg_toplevel_listener = {
	.configure = xdg_toplevel_handle_configure,
	.close = xdg_toplevel_handle_close,
	.configure_bounds = xdg_toplevel_handle_configure_bounds,
	.wm_capabilities = xdg_toplevel_handle_wm_capabilities,
};

/* --- wp_fractional_scale_v1 --- */
static void fractional_scale_handle_preferred_scale(void *data, struct wp_fractional_scale_v1 *fs, uint32_t scale) {
	(void)fs;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (scale > 0) {
		win->frac_scale = (double)scale / 120.0;
		if (win->cbs.on_scale) {
			win->cbs.on_scale(win->cbs.user_data, win->frac_scale);
		}
	}
}

static const struct wp_fractional_scale_v1_listener witty_fractional_scale_listener = {
	.preferred_scale = fractional_scale_handle_preferred_scale,
};

/* --- wl_keyboard --- */
static void wl_keyboard_handle_keymap(void *data, struct wl_keyboard *kbd, uint32_t format, int32_t fd, uint32_t size) {
	(void)kbd;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (format != WL_KEYBOARD_KEYMAP_FORMAT_XKB_V1 || fd < 0) {
		if (fd >= 0) close(fd);
		return;
	}
	char *map_str = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
	close(fd);
	if (map_str == MAP_FAILED) {
		return;
	}
	if (witty_xkb_load()) {
		if (!win->xkb_ctx) {
			win->xkb_ctx = g_xkb.context_new(0);
		}
		if (win->xkb_ctx) {
			struct xkb_keymap *km = g_xkb.keymap_new_from_string(win->xkb_ctx, map_str, WITTY_XKB_KEYMAP_FORMAT_TEXT_V1, 0);
			if (km) {
				struct xkb_state *st = g_xkb.state_new(km);
				if (st) {
					if (win->xkb_state) g_xkb.state_unref(win->xkb_state);
					if (win->xkb_keymap) g_xkb.keymap_unref(win->xkb_keymap);
					win->xkb_keymap = km;
					win->xkb_state = st;
					win->mod_shift = g_xkb.keymap_mod_get_index(km, "Shift");
					win->mod_ctrl = g_xkb.keymap_mod_get_index(km, "Control");
					win->mod_alt = g_xkb.keymap_mod_get_index(km, "Mod1");
					win->mod_super = g_xkb.keymap_mod_get_index(km, "Mod4");
					win->mod_caps = g_xkb.keymap_mod_get_index(km, "Lock");
					win->mod_num = g_xkb.keymap_mod_get_index(km, "Mod2");
				} else {
					g_xkb.keymap_unref(km);
				}
			}
		}
	}
	munmap(map_str, size);
}

static void wl_keyboard_handle_enter(void *data, struct wl_keyboard *kbd, uint32_t serial, struct wl_surface *surface, struct wl_array *keys) {
	(void)kbd; (void)surface; (void)keys;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->seat_serial = serial;
}

static void wl_keyboard_handle_leave(void *data, struct wl_keyboard *kbd, uint32_t serial, struct wl_surface *surface) {
	(void)kbd; (void)serial; (void)surface;
	WittyWlWindow *win = (WittyWlWindow *)data;
	witty_stop_repeat(win);
}

static void wl_keyboard_handle_key(void *data, struct wl_keyboard *kbd, uint32_t serial, uint32_t time, uint32_t key, uint32_t state) {
	(void)kbd; (void)time;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->seat_serial = serial;
	uint32_t xkb_code = key + 8u;
	if (state == WL_KEYBOARD_KEY_STATE_PRESSED) {
		witty_dispatch_xkb_key(win, key, xkb_code, WITTY_XKB_KEY_DOWN, false);
		if (win->xkb_keymap && g_xkb.ready && g_xkb.keymap_key_repeats(win->xkb_keymap, xkb_code)) {
			witty_start_repeat(win, key, xkb_code);
		} else {
			witty_stop_repeat(win);
		}
	} else {
		if (win->repeat_active && win->repeat_keycode == key) {
			witty_stop_repeat(win);
		}
		witty_dispatch_xkb_key(win, key, xkb_code, WITTY_XKB_KEY_UP, false);
	}
}

static void wl_keyboard_handle_modifiers(void *data, struct wl_keyboard *kbd, uint32_t serial, uint32_t mods_depressed, uint32_t mods_latched, uint32_t mods_locked, uint32_t group) {
	(void)kbd; (void)serial;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->xkb_state && g_xkb.ready) {
		g_xkb.state_update_mask(win->xkb_state, mods_depressed, mods_latched, mods_locked, 0, 0, group);
	}
}

static void wl_keyboard_handle_repeat_info(void *data, struct wl_keyboard *kbd, int32_t rate, int32_t delay) {
	(void)kbd;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->repeat_rate = rate;
	win->repeat_delay = delay;
}

static const struct wl_keyboard_listener witty_wl_keyboard_listener = {
	.keymap = wl_keyboard_handle_keymap,
	.enter = wl_keyboard_handle_enter,
	.leave = wl_keyboard_handle_leave,
	.key = wl_keyboard_handle_key,
	.modifiers = wl_keyboard_handle_modifiers,
	.repeat_info = wl_keyboard_handle_repeat_info,
};

/* --- wl_pointer --- */
static void wl_pointer_handle_enter(void *data, struct wl_pointer *ptr, uint32_t serial, struct wl_surface *surface, wl_fixed_t sx, wl_fixed_t sy) {
	(void)ptr; (void)surface;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->pointer_inside = true;
	win->pointer_serial = serial;
	win->seat_serial = serial;
	if (!win->cursor_visible) {
		wl_pointer_set_cursor(win->pointer, serial, NULL, 0, 0);
	} else if (win->cursor_shape_dev && win->last_cursor_shape > 0) {
		wp_cursor_shape_device_v1_set_shape(win->cursor_shape_dev, serial, win->last_cursor_shape);
	}
	if (win->cbs.on_pointer_motion) {
		win->cbs.on_pointer_motion(win->cbs.user_data, wl_fixed_to_double(sx), wl_fixed_to_double(sy));
	}
}

static void wl_pointer_handle_leave(void *data, struct wl_pointer *ptr, uint32_t serial, struct wl_surface *surface) {
	(void)ptr; (void)serial; (void)surface;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->pointer_inside = false;
	if (win->cbs.on_pointer_leave) {
		win->cbs.on_pointer_leave(win->cbs.user_data);
	}
}

static void wl_pointer_handle_motion(void *data, struct wl_pointer *ptr, uint32_t time, wl_fixed_t sx, wl_fixed_t sy) {
	(void)ptr; (void)time;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->cbs.on_pointer_motion) {
		win->cbs.on_pointer_motion(win->cbs.user_data, wl_fixed_to_double(sx), wl_fixed_to_double(sy));
	}
}

static void wl_pointer_handle_button(void *data, struct wl_pointer *ptr, uint32_t serial, uint32_t time, uint32_t button, uint32_t state) {
	(void)ptr; (void)time;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->seat_serial = serial;
	if (win->cbs.on_pointer_button) {
		win->cbs.on_pointer_button(win->cbs.user_data, button, state == WL_POINTER_BUTTON_STATE_PRESSED);
	}
}

static void wl_pointer_handle_axis(void *data, struct wl_pointer *ptr, uint32_t time, uint32_t axis, wl_fixed_t value) {
	(void)ptr; (void)time;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (!win->cbs.on_pointer_axis) return;
	double v = -wl_fixed_to_double(value);
	if (axis == WL_POINTER_AXIS_VERTICAL_SCROLL) {
		win->cbs.on_pointer_axis(win->cbs.user_data, 0.0, v, true);
	} else {
		win->cbs.on_pointer_axis(win->cbs.user_data, v, 0.0, true);
	}
}

static void wl_pointer_handle_frame(void *data, struct wl_pointer *ptr) { (void)data; (void)ptr; }
static void wl_pointer_handle_axis_source(void *data, struct wl_pointer *ptr, uint32_t src) { (void)data; (void)ptr; (void)src; }
static void wl_pointer_handle_axis_stop(void *data, struct wl_pointer *ptr, uint32_t time, uint32_t axis) { (void)data; (void)ptr; (void)time; (void)axis; }
static void wl_pointer_handle_axis_discrete(void *data, struct wl_pointer *ptr, uint32_t axis, int32_t discrete) { (void)data; (void)ptr; (void)axis; (void)discrete; }
static void wl_pointer_handle_axis_value120(void *data, struct wl_pointer *ptr, uint32_t axis, int32_t value120) { (void)data; (void)ptr; (void)axis; (void)value120; }
static void wl_pointer_handle_axis_relative_direction(void *data, struct wl_pointer *ptr, uint32_t axis, uint32_t dir) { (void)data; (void)ptr; (void)axis; (void)dir; }

static const struct wl_pointer_listener witty_wl_pointer_listener = {
	.enter = wl_pointer_handle_enter,
	.leave = wl_pointer_handle_leave,
	.motion = wl_pointer_handle_motion,
	.button = wl_pointer_handle_button,
	.frame = wl_pointer_handle_frame,
	.axis = wl_pointer_handle_axis,
	.axis_source = wl_pointer_handle_axis_source,
	.axis_stop = wl_pointer_handle_axis_stop,
	.axis_discrete = wl_pointer_handle_axis_discrete,
	.axis_value120 = wl_pointer_handle_axis_value120,
	.axis_relative_direction = wl_pointer_handle_axis_relative_direction,
};

/* --- zwp_text_input_v3 IME --- */
static void ti_handle_enter(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
	(void)surface;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->ime_enabled = true;
	zwp_text_input_v3_enable(ti);
	zwp_text_input_v3_set_content_type(ti, ZWP_TEXT_INPUT_V3_CONTENT_HINT_NONE, ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_TERMINAL);
	zwp_text_input_v3_set_cursor_rectangle(ti, win->ime_rect_x, win->ime_rect_y, win->ime_rect_w, win->ime_rect_h);
	zwp_text_input_v3_commit(ti);
}

static void ti_handle_leave(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
	(void)surface;
	WittyWlWindow *win = (WittyWlWindow *)data;
	win->ime_enabled = false;
	free(win->ime_pending_preedit); win->ime_pending_preedit = NULL; win->ime_pending_preedit_len = 0;
	free(win->ime_pending_commit); win->ime_pending_commit = NULL; win->ime_pending_commit_len = 0;
	zwp_text_input_v3_disable(ti);
	zwp_text_input_v3_commit(ti);
	if (win->cbs.on_ime_preedit) {
		win->cbs.on_ime_preedit(win->cbs.user_data, NULL, 0);
	}
}

static void ti_handle_preedit_string(void *data, struct zwp_text_input_v3 *ti, const char *text, int32_t cursor_begin, int32_t cursor_end) {
	(void)ti; (void)cursor_begin; (void)cursor_end;
	WittyWlWindow *win = (WittyWlWindow *)data;
	free(win->ime_pending_preedit);
	if (text && text[0]) {
		size_t n = strlen(text);
		win->ime_pending_preedit = (char *)malloc(n + 1);
		if (win->ime_pending_preedit) {
			memcpy(win->ime_pending_preedit, text, n + 1);
			win->ime_pending_preedit_len = (int32_t)n;
		}
	} else {
		win->ime_pending_preedit = NULL;
		win->ime_pending_preedit_len = 0;
	}
}

static void ti_handle_commit_string(void *data, struct zwp_text_input_v3 *ti, const char *text) {
	(void)ti;
	WittyWlWindow *win = (WittyWlWindow *)data;
	free(win->ime_pending_commit);
	if (text && text[0]) {
		size_t n = strlen(text);
		win->ime_pending_commit = (char *)malloc(n + 1);
		if (win->ime_pending_commit) {
			memcpy(win->ime_pending_commit, text, n + 1);
			win->ime_pending_commit_len = (int32_t)n;
		}
	} else {
		win->ime_pending_commit = NULL;
		win->ime_pending_commit_len = 0;
	}
}

static void ti_handle_delete_surrounding_text(void *data, struct zwp_text_input_v3 *ti, uint32_t before, uint32_t after) {
	(void)data; (void)ti; (void)before; (void)after;
}

static void ti_handle_done(void *data, struct zwp_text_input_v3 *ti, uint32_t serial) {
	(void)ti; (void)serial;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->ime_pending_commit) {
		if (win->cbs.on_ime_preedit) {
			win->cbs.on_ime_preedit(win->cbs.user_data, NULL, 0);
		}
		if (win->cbs.on_ime_commit) {
			win->cbs.on_ime_commit(win->cbs.user_data, win->ime_pending_commit, win->ime_pending_commit_len);
		}
		free(win->ime_pending_commit);
		win->ime_pending_commit = NULL;
		win->ime_pending_commit_len = 0;
	}
	if (win->ime_pending_preedit) {
		if (win->cbs.on_ime_preedit) {
			win->cbs.on_ime_preedit(win->cbs.user_data, win->ime_pending_preedit, win->ime_pending_preedit_len);
		}
		free(win->ime_pending_preedit);
		win->ime_pending_preedit = NULL;
		win->ime_pending_preedit_len = 0;
	}
}

static const struct zwp_text_input_v3_listener witty_text_input_listener = {
	.enter = ti_handle_enter,
	.leave = ti_handle_leave,
	.preedit_string = ti_handle_preedit_string,
	.commit_string = ti_handle_commit_string,
	.delete_surrounding_text = ti_handle_delete_surrounding_text,
	.done = ti_handle_done,
};

/* --- wl_data_device / wl_data_offer / wl_data_source (clipboard) --- */
static void data_offer_handle_offer(void *data, struct wl_data_offer *offer, const char *mime) {
	(void)offer;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (!mime) return;
	if (strcmp(mime, "text/plain;charset=utf-8") == 0) {
		win->pending_offer_has_utf8 = true;
	} else if (strcmp(mime, "text/plain") == 0) {
		win->pending_offer_has_text = true;
	}
}
static void data_offer_handle_source_actions(void *data, struct wl_data_offer *offer, uint32_t actions) { (void)data; (void)offer; (void)actions; }
static void data_offer_handle_action(void *data, struct wl_data_offer *offer, uint32_t action) { (void)data; (void)offer; (void)action; }

static const struct wl_data_offer_listener witty_data_offer_listener = {
	.offer = data_offer_handle_offer,
	.source_actions = data_offer_handle_source_actions,
	.action = data_offer_handle_action,
};

static void data_device_handle_data_offer(void *data, struct wl_data_device *dev, struct wl_data_offer *offer) {
	(void)dev;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->pending_offer && win->pending_offer != win->selection_offer) {
		wl_data_offer_destroy(win->pending_offer);
	}
	win->pending_offer = offer;
	win->pending_offer_has_utf8 = false;
	win->pending_offer_has_text = false;
	if (offer) {
		wl_data_offer_add_listener(offer, &witty_data_offer_listener, win);
	}
}

static void data_device_handle_enter(void *data, struct wl_data_device *dev, uint32_t serial, struct wl_surface *s, wl_fixed_t x, wl_fixed_t y, struct wl_data_offer *id) {
	(void)data; (void)dev; (void)serial; (void)s; (void)x; (void)y; (void)id;
}
static void data_device_handle_leave(void *data, struct wl_data_device *dev) { (void)data; (void)dev; }
static void data_device_handle_motion(void *data, struct wl_data_device *dev, uint32_t t, wl_fixed_t x, wl_fixed_t y) { (void)data; (void)dev; (void)t; (void)x; (void)y; }
static void data_device_handle_drop(void *data, struct wl_data_device *dev) { (void)data; (void)dev; }

static void data_device_handle_selection(void *data, struct wl_data_device *dev, struct wl_data_offer *offer) {
	(void)dev;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->selection_offer && win->selection_offer != offer) {
		wl_data_offer_destroy(win->selection_offer);
	}
	win->selection_offer = offer;
	if (offer && offer == win->pending_offer) {
		win->selection_offer_has_utf8 = win->pending_offer_has_utf8;
		win->selection_offer_has_text = win->pending_offer_has_text;
		win->pending_offer = NULL;
	} else {
		win->selection_offer_has_utf8 = false;
		win->selection_offer_has_text = false;
	}
}

static const struct wl_data_device_listener witty_data_device_listener = {
	.data_offer = data_device_handle_data_offer,
	.enter = data_device_handle_enter,
	.leave = data_device_handle_leave,
	.motion = data_device_handle_motion,
	.drop = data_device_handle_drop,
	.selection = data_device_handle_selection,
};

static void data_source_handle_target(void *data, struct wl_data_source *src, const char *mime) { (void)data; (void)src; (void)mime; }
static void data_source_handle_send(void *data, struct wl_data_source *src, const char *mime, int32_t fd) {
	(void)src; (void)mime;
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (fd >= 0) {
		if (win->clip_data && win->clip_len > 0) {
			ssize_t off = 0;
			while (off < win->clip_len) {
				ssize_t n = write(fd, win->clip_data + off, (size_t)(win->clip_len - off));
				if (n <= 0) break;
				off += n;
			}
		}
		close(fd);
	}
}
static void data_source_handle_cancelled(void *data, struct wl_data_source *src) {
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->data_source == src) {
		win->data_source = NULL;
	}
	wl_data_source_destroy(src);
}
static void data_source_handle_dnd_drop_performed(void *data, struct wl_data_source *src) { (void)data; (void)src; }
static void data_source_handle_dnd_finished(void *data, struct wl_data_source *src) { (void)data; (void)src; }
static void data_source_handle_action(void *data, struct wl_data_source *src, uint32_t action) { (void)data; (void)src; (void)action; }

static const struct wl_data_source_listener witty_data_source_listener = {
	.target = data_source_handle_target,
	.send = data_source_handle_send,
	.cancelled = data_source_handle_cancelled,
	.dnd_drop_performed = data_source_handle_dnd_drop_performed,
	.dnd_finished = data_source_handle_dnd_finished,
	.action = data_source_handle_action,
};

/* --- wl_seat --- */
static void wl_seat_handle_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
	WittyWlWindow *win = (WittyWlWindow *)data;
	if ((caps & WL_SEAT_CAPABILITY_KEYBOARD) && !win->keyboard) {
		win->keyboard = wl_seat_get_keyboard(seat);
		if (win->keyboard) {
			wl_keyboard_add_listener(win->keyboard, &witty_wl_keyboard_listener, win);
		}
	} else if (!(caps & WL_SEAT_CAPABILITY_KEYBOARD) && win->keyboard) {
		witty_stop_repeat(win);
		wl_keyboard_destroy(win->keyboard);
		win->keyboard = NULL;
	}

	if ((caps & WL_SEAT_CAPABILITY_POINTER) && !win->pointer) {
		win->pointer = wl_seat_get_pointer(seat);
		if (win->pointer) {
			wl_pointer_add_listener(win->pointer, &witty_wl_pointer_listener, win);
			if (win->cursor_shape_mgr && !win->cursor_shape_dev) {
				win->cursor_shape_dev = wp_cursor_shape_manager_v1_get_pointer(win->cursor_shape_mgr, win->pointer);
			}
		}
	} else if (!(caps & WL_SEAT_CAPABILITY_POINTER) && win->pointer) {
		if (win->cursor_shape_dev) {
			wp_cursor_shape_device_v1_destroy(win->cursor_shape_dev);
			win->cursor_shape_dev = NULL;
		}
		wl_pointer_destroy(win->pointer);
		win->pointer = NULL;
	}
}

static void wl_seat_handle_name(void *data, struct wl_seat *seat, const char *name) {
	(void)data; (void)seat; (void)name;
}

static const struct wl_seat_listener witty_wl_seat_listener = {
	.capabilities = wl_seat_handle_capabilities,
	.name = wl_seat_handle_name,
};

/* --- wl_registry --- */
static void witty_destroy_output_entry(WittyWlOutputEntry *entry) {
	if (!entry || !entry->output) {
		return;
	}
#ifdef WL_OUTPUT_RELEASE_SINCE_VERSION
	if (entry->version >= WL_OUTPUT_RELEASE_SINCE_VERSION) {
		wl_output_release(entry->output);
	} else {
		wl_output_destroy(entry->output);
	}
#else
	wl_output_destroy(entry->output);
#endif
	entry->output = NULL;
}

static bool witty_track_output(WittyWlWindow *win, struct wl_output *output, uint32_t name, uint32_t version) {
	if (!win || !output) {
		return false;
	}
	if (win->output_count == win->output_cap) {
		size_t new_cap = win->output_cap > 0 ? win->output_cap * 2 : 4;
		WittyWlOutputEntry *next = (WittyWlOutputEntry *)realloc(win->outputs, new_cap * sizeof(WittyWlOutputEntry));
		if (!next) {
			return false;
		}
		win->outputs = next;
		win->output_cap = new_cap;
	}
	win->outputs[win->output_count++] = (WittyWlOutputEntry){
		.output = output,
		.name = name,
		.version = version,
	};
	return true;
}

static void witty_remove_output(WittyWlWindow *win, uint32_t name) {
	if (!win || !win->outputs) {
		return;
	}
	for (size_t i = 0; i < win->output_count; ++i) {
		if (win->outputs[i].name == name) {
			witty_destroy_output_entry(&win->outputs[i]);
			if (i + 1 < win->output_count) {
				memmove(&win->outputs[i], &win->outputs[i + 1], (win->output_count - (i + 1)) * sizeof(WittyWlOutputEntry));
			}
			--win->output_count;
			return;
		}
	}
}

static void wl_registry_handle_global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t version) {
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (strcmp(iface, wl_compositor_interface.name) == 0) {
		uint32_t v = version < 6 ? version : 6;
		win->compositor = (struct wl_compositor *)wl_registry_bind(reg, name, &wl_compositor_interface, v);
	} else if (strcmp(iface, wl_shm_interface.name) == 0) {
		win->shm = (struct wl_shm *)wl_registry_bind(reg, name, &wl_shm_interface, 1);
	} else if (strcmp(iface, xdg_wm_base_interface.name) == 0) {
		uint32_t v = version < 5 ? version : 5;
		win->xdg_wm_base = (struct xdg_wm_base *)wl_registry_bind(reg, name, &xdg_wm_base_interface, v);
		xdg_wm_base_add_listener(win->xdg_wm_base, &witty_xdg_wm_base_listener, win);
	} else if (strcmp(iface, wl_seat_interface.name) == 0) {
		uint32_t v = version < 7 ? version : 7;
		win->seat = (struct wl_seat *)wl_registry_bind(reg, name, &wl_seat_interface, v);
		wl_seat_add_listener(win->seat, &witty_wl_seat_listener, win);
	} else if (strcmp(iface, wl_output_interface.name) == 0) {
		uint32_t v = version < 4 ? version : 4;
		struct wl_output *out = (struct wl_output *)wl_registry_bind(reg, name, &wl_output_interface, v);
		if (out) {
			wl_output_add_listener(out, &witty_wl_output_listener, win);
			if (!witty_track_output(win, out, name, v)) {
				WittyWlOutputEntry tmp = { .output = out, .name = name, .version = v };
				witty_destroy_output_entry(&tmp);
			}
		}
	} else if (strcmp(iface, zxdg_decoration_manager_v1_interface.name) == 0) {
		win->decoration_mgr = (struct zxdg_decoration_manager_v1 *)wl_registry_bind(reg, name, &zxdg_decoration_manager_v1_interface, 1);
	} else if (strcmp(iface, wp_viewporter_interface.name) == 0) {
		win->viewporter = (struct wp_viewporter *)wl_registry_bind(reg, name, &wp_viewporter_interface, 1);
	} else if (strcmp(iface, wp_fractional_scale_manager_v1_interface.name) == 0) {
		win->fractional_scale_mgr = (struct wp_fractional_scale_manager_v1 *)wl_registry_bind(reg, name, &wp_fractional_scale_manager_v1_interface, 1);
	} else if (strcmp(iface, wp_cursor_shape_manager_v1_interface.name) == 0) {
		win->cursor_shape_mgr = (struct wp_cursor_shape_manager_v1 *)wl_registry_bind(reg, name, &wp_cursor_shape_manager_v1_interface, 1);
	} else if (strcmp(iface, zwp_text_input_manager_v3_interface.name) == 0) {
		win->text_input_mgr = (struct zwp_text_input_manager_v3 *)wl_registry_bind(reg, name, &zwp_text_input_manager_v3_interface, 1);
	} else if (strcmp(iface, wl_data_device_manager_interface.name) == 0) {
		uint32_t v = version < 3 ? version : 3;
		win->data_device_mgr = (struct wl_data_device_manager *)wl_registry_bind(reg, name, &wl_data_device_manager_interface, v);
	}
}

static void wl_registry_handle_global_remove(void *data, struct wl_registry *reg, uint32_t name) {
	(void)reg;
	witty_remove_output((WittyWlWindow *)data, name);
}

static const struct wl_registry_listener witty_wl_registry_listener = {
	.global = wl_registry_handle_global,
	.global_remove = wl_registry_handle_global_remove,
};

static void set_err(char *buf, int len, const char *msg) {
	if (buf && len > 0) {
		snprintf(buf, (size_t)len, "%s", msg ? msg : "unknown error");
	}
}

void *witty_wl_init(const char *app_id, const char *title, int32_t width, int32_t height, bool fullscreen, bool decorated, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len) {
	WittyWlWindow *win = (WittyWlWindow *)calloc(1, sizeof(WittyWlWindow));
	if (!win) {
		set_err(err_buf, err_buf_len, "out of memory allocating Wayland window");
		return NULL;
	}
	win->shm_fd = -1;
	win->front_slot = -1;
	win->repeat_timer_fd = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK | TFD_CLOEXEC);
	win->wakeup_efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	win->logical_w = width > 0 ? width : 800;
	win->logical_h = height > 0 ? height : 600;
	win->int_scale = 1;
	win->frac_scale = 1.0;
	win->repeat_rate = 25;
	win->repeat_delay = 500;
	win->cursor_visible = true;
	win->last_cursor_shape = WITTY_WL_CURSOR_TEXT;
	if (cbs) win->cbs = *cbs;

	win->display = wl_display_connect(NULL);
	if (!win->display) {
		set_err(err_buf, err_buf_len, "wl_display_connect failed (no active Wayland compositor)");
		witty_wl_deinit(win);
		return NULL;
	}

	win->registry = wl_display_get_registry(win->display);
	wl_registry_add_listener(win->registry, &witty_wl_registry_listener, win);
	wl_display_roundtrip(win->display);

	if (!win->compositor || !win->shm || !win->xdg_wm_base) {
		set_err(err_buf, err_buf_len, "Wayland compositor missing wl_compositor, wl_shm, or xdg_wm_base");
		witty_wl_deinit(win);
		return NULL;
	}

	win->surface = wl_compositor_create_surface(win->compositor);
	if (!win->surface) {
		set_err(err_buf, err_buf_len, "wl_compositor_create_surface failed");
		witty_wl_deinit(win);
		return NULL;
	}

	win->xdg_surface = xdg_wm_base_get_xdg_surface(win->xdg_wm_base, win->surface);
	xdg_surface_add_listener(win->xdg_surface, &witty_xdg_surface_listener, win);
	win->xdg_toplevel = xdg_surface_get_toplevel(win->xdg_surface);
	xdg_toplevel_add_listener(win->xdg_toplevel, &witty_xdg_toplevel_listener, win);

	if (app_id && app_id[0]) {
		xdg_toplevel_set_app_id(win->xdg_toplevel, app_id);
	}
	xdg_toplevel_set_title(win->xdg_toplevel, (title && title[0]) ? title : "Witty");

	if (win->decoration_mgr) {
		win->decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(win->decoration_mgr, win->xdg_toplevel);
		if (win->decoration) {
			zxdg_toplevel_decoration_v1_set_mode(win->decoration,
				decorated ? ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE : ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE);
		}
	}

	if (win->fractional_scale_mgr) {
		win->fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(win->fractional_scale_mgr, win->surface);
		if (win->fractional_scale) {
			wp_fractional_scale_v1_add_listener(win->fractional_scale, &witty_fractional_scale_listener, win);
		}
	}
	if (win->viewporter) {
		win->viewport = wp_viewporter_get_viewport(win->viewporter, win->surface);
	}

	if (win->seat) {
		if (win->data_device_mgr) {
			win->data_device = wl_data_device_manager_get_data_device(win->data_device_mgr, win->seat);
			if (win->data_device) {
				wl_data_device_add_listener(win->data_device, &witty_data_device_listener, win);
			}
		}
		if (win->text_input_mgr) {
			win->text_input = zwp_text_input_manager_v3_get_text_input(win->text_input_mgr, win->seat);
			if (win->text_input) {
				zwp_text_input_v3_add_listener(win->text_input, &witty_text_input_listener, win);
			}
		}
	}

	if (fullscreen) {
		xdg_toplevel_set_fullscreen(win->xdg_toplevel, NULL);
	}

	witty_wl_set_opaque(win, opaque);
	wl_surface_commit(win->surface);
	wl_display_roundtrip(win->display);
	return win;
}

void witty_wl_deinit(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win) return;
	witty_stop_repeat(win);
	witty_destroy_shm(win);
	if (win->frame_cb) {
		wl_callback_destroy(win->frame_cb);
		win->frame_cb = NULL;
	}
	if (win->data_source) wl_data_source_destroy(win->data_source);
	if (win->selection_offer) wl_data_offer_destroy(win->selection_offer);
	if (win->pending_offer && win->pending_offer != win->selection_offer) wl_data_offer_destroy(win->pending_offer);
	if (win->data_device) wl_data_device_destroy(win->data_device);
	if (win->text_input) zwp_text_input_v3_destroy(win->text_input);
	if (win->cursor_shape_dev) wp_cursor_shape_device_v1_destroy(win->cursor_shape_dev);
	if (win->pointer) wl_pointer_destroy(win->pointer);
	if (win->keyboard) wl_keyboard_destroy(win->keyboard);
	if (win->fractional_scale) wp_fractional_scale_v1_destroy(win->fractional_scale);
	if (win->viewport) wp_viewport_destroy(win->viewport);
	if (win->decoration) zxdg_toplevel_decoration_v1_destroy(win->decoration);
	if (win->xdg_toplevel) xdg_toplevel_destroy(win->xdg_toplevel);
	if (win->xdg_surface) xdg_surface_destroy(win->xdg_surface);
	if (win->surface) wl_surface_destroy(win->surface);
	if (win->cursor_shape_mgr) wp_cursor_shape_manager_v1_destroy(win->cursor_shape_mgr);
	if (win->fractional_scale_mgr) wp_fractional_scale_manager_v1_destroy(win->fractional_scale_mgr);
	if (win->viewporter) wp_viewporter_destroy(win->viewporter);
	if (win->decoration_mgr) zxdg_decoration_manager_v1_destroy(win->decoration_mgr);
	if (win->text_input_mgr) zwp_text_input_manager_v3_destroy(win->text_input_mgr);
	if (win->data_device_mgr) wl_data_device_manager_destroy(win->data_device_mgr);
	for (size_t i = 0; i < win->output_count; ++i) {
		witty_destroy_output_entry(&win->outputs[i]);
	}
	free(win->outputs);
	win->outputs = NULL;
	win->output_count = 0;
	win->output_cap = 0;
	if (win->seat) wl_seat_destroy(win->seat);
	if (win->xdg_wm_base) xdg_wm_base_destroy(win->xdg_wm_base);
	if (win->shm) wl_shm_destroy(win->shm);
	if (win->compositor) wl_compositor_destroy(win->compositor);
	if (win->registry) wl_registry_destroy(win->registry);
	if (win->display) wl_display_disconnect(win->display);

	if (win->xkb_state && g_xkb.ready) g_xkb.state_unref(win->xkb_state);
	if (win->xkb_keymap && g_xkb.ready) g_xkb.keymap_unref(win->xkb_keymap);
	if (win->xkb_ctx && g_xkb.ready) g_xkb.context_unref(win->xkb_ctx);

	if (win->repeat_timer_fd >= 0) close(win->repeat_timer_fd);
	if (win->wakeup_efd >= 0) close(win->wakeup_efd);
	free(win->clip_data);
	free(win->ime_pending_preedit);
	free(win->ime_pending_commit);
	free(win);
}

void witty_wl_set_title(void *win_ptr, const char *title) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->xdg_toplevel) return;
	xdg_toplevel_set_title(win->xdg_toplevel, (title && title[0]) ? title : "Witty");
	if (win->display) wl_display_flush(win->display);
}

void witty_wl_set_fullscreen(void *win_ptr, bool fullscreen) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->xdg_toplevel) return;
	if (fullscreen) {
		xdg_toplevel_set_fullscreen(win->xdg_toplevel, NULL);
	} else {
		xdg_toplevel_unset_fullscreen(win->xdg_toplevel);
	}
	if (win->display) wl_display_flush(win->display);
}

void witty_wl_set_maximized(void *win_ptr, bool maximized) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->xdg_toplevel) return;
	if (maximized) {
		xdg_toplevel_set_maximized(win->xdg_toplevel);
	} else {
		xdg_toplevel_unset_maximized(win->xdg_toplevel);
	}
	if (win->display) wl_display_flush(win->display);
}

void witty_wl_set_opaque(void *win_ptr, bool opaque) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->surface || !win->compositor) return;
	if (opaque) {
		struct wl_region *reg = wl_compositor_create_region(win->compositor);
		if (reg) {
			wl_region_add(reg, 0, 0, INT32_MAX, INT32_MAX);
			wl_surface_set_opaque_region(win->surface, reg);
			wl_region_destroy(reg);
			win->opaque_region_set = true;
		}
	} else if (win->opaque_region_set) {
		wl_surface_set_opaque_region(win->surface, NULL);
		win->opaque_region_set = false;
	}
}

void witty_wl_set_cursor_shape(void *win_ptr, uint32_t shape) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win) return;
	win->last_cursor_shape = shape;
	if (win->cursor_visible && win->pointer_inside && win->cursor_shape_dev && win->pointer_serial != 0) {
		wp_cursor_shape_device_v1_set_shape(win->cursor_shape_dev, win->pointer_serial, shape);
		if (win->display) wl_display_flush(win->display);
	}
}

void witty_wl_set_cursor_visible(void *win_ptr, bool visible) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || win->cursor_visible == visible) return;
	win->cursor_visible = visible;
	if (win->pointer_inside && win->pointer && win->pointer_serial != 0) {
		if (!visible) {
			wl_pointer_set_cursor(win->pointer, win->pointer_serial, NULL, 0, 0);
		} else if (win->cursor_shape_dev && win->last_cursor_shape > 0) {
			wp_cursor_shape_device_v1_set_shape(win->cursor_shape_dev, win->pointer_serial, win->last_cursor_shape);
		}
		if (win->display) wl_display_flush(win->display);
	}
}

void witty_wl_set_ime_rect(void *win_ptr, int32_t x, int32_t y, int32_t width, int32_t height) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win) return;
	win->ime_rect_x = x;
	win->ime_rect_y = y;
	win->ime_rect_w = width > 1 ? width : 2;
	win->ime_rect_h = height > 1 ? height : 1;
	if (win->text_input && win->ime_enabled) {
		zwp_text_input_v3_set_cursor_rectangle(win->text_input, win->ime_rect_x, win->ime_rect_y, win->ime_rect_w, win->ime_rect_h);
		zwp_text_input_v3_commit(win->text_input);
		if (win->display) wl_display_flush(win->display);
	}
}

void witty_wl_set_ime_enabled(void *win_ptr, bool enabled) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->text_input) return;
	win->ime_enabled = enabled;
	if (enabled) {
		zwp_text_input_v3_enable(win->text_input);
	} else {
		zwp_text_input_v3_disable(win->text_input);
	}
	zwp_text_input_v3_commit(win->text_input);
	if (win->display) wl_display_flush(win->display);
}

int witty_wl_present_bgra(void *win_ptr, const uint32_t *bgra, uint32_t width, uint32_t height, int32_t logical_width, int32_t logical_height, bool opaque) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->surface || !win->configured || !bgra || width == 0 || height == 0) {
		return -1;
	}
	if (!witty_ensure_shm(win, width, height, opaque)) {
		return -1;
	}

	int slot_idx = -1;
	for (int attempt = 0; attempt < 2; ++attempt) {
		int idx = (win->next_slot + attempt) & 1;
		if (!win->slots[idx].busy) {
			slot_idx = idx;
			break;
		}
	}
	if (slot_idx < 0) {
		wl_display_dispatch_pending(win->display);
		for (int attempt = 0; attempt < 2; ++attempt) {
			int idx = (win->next_slot + attempt) & 1;
			if (!win->slots[idx].busy) {
				slot_idx = idx;
				break;
			}
		}
	}
	if (slot_idx < 0) {
		/* Both wl_shm buffers are held by compositor; caller defers present. */
		return 1;
	}

	WittyWlShmSlot *slot = &win->slots[slot_idx];
	const uint32_t *front = (win->front_slot >= 0 && win->front_slot != slot_idx)
		? win->slots[win->front_slot].pixels
		: NULL;
	WittyWlRect damage_rects[32];
	int n_rects = witty_wl_sync_shm_double_buffered(bgra, slot->pixels, front, width, height, slot->needs_full_sync, damage_rects, 32);

	if (n_rects <= 0) {
		return 0;
	}
	slot->needs_full_sync = false;

	witty_wl_set_opaque(win, opaque);

	if (win->viewport && logical_width > 0 && logical_height > 0) {
		wl_surface_set_buffer_scale(win->surface, 1);
		wp_viewport_set_destination(win->viewport, logical_width, logical_height);
	} else {
		wl_surface_set_buffer_scale(win->surface, win->int_scale > 0 ? win->int_scale : 1);
	}

	wl_surface_attach(win->surface, slot->buffer, 0, 0);
	for (int i = 0; i < n_rects; ++i) {
		wl_surface_damage_buffer(win->surface, damage_rects[i].x, damage_rects[i].y, damage_rects[i].width, damage_rects[i].height);
	}
	if (!win->frame_cb) {
		win->frame_cb = wl_surface_frame(win->surface);
		if (win->frame_cb) {
			wl_callback_add_listener(win->frame_cb, &witty_wl_frame_listener, win);
		}
	}
	slot->busy = true;
	win->front_slot = slot_idx;
	win->next_slot = (slot_idx + 1) & 1;
	wl_surface_commit(win->surface);
	wl_display_flush(win->display);
	return 0;
}

bool witty_wl_clipboard_write(void *win_ptr, const char *data, int32_t len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->data_device_mgr || !win->data_device || win->seat_serial == 0) {
		return false;
	}
	char *copy = (char *)malloc((size_t)(len > 0 ? len : 0) + 1);
	if (!copy) return false;
	if (len > 0 && data) memcpy(copy, data, (size_t)len);
	copy[len > 0 ? len : 0] = '\0';

	if (win->data_source) {
		wl_data_source_destroy(win->data_source);
		win->data_source = NULL;
	}
	free(win->clip_data);
	win->clip_data = copy;
	win->clip_len = len > 0 ? len : 0;

	win->data_source = wl_data_device_manager_create_data_source(win->data_device_mgr);
	if (!win->data_source) return false;
	wl_data_source_add_listener(win->data_source, &witty_data_source_listener, win);
	wl_data_source_offer(win->data_source, "text/plain;charset=utf-8");
	wl_data_source_offer(win->data_source, "text/plain");
	wl_data_device_set_selection(win->data_device, win->data_source, win->seat_serial);
	wl_display_flush(win->display);
	return true;
}

int32_t witty_wl_clipboard_read(void *win_ptr, char *buf, int32_t max_len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->selection_offer || !buf || max_len <= 0) {
		return -1;
	}
	const char *mime = NULL;
	if (win->selection_offer_has_utf8) {
		mime = "text/plain;charset=utf-8";
	} else if (win->selection_offer_has_text) {
		mime = "text/plain";
	} else {
		return -1;
	}
	int fds[2] = {-1, -1};
	if (pipe2(fds, O_CLOEXEC) != 0) {
		return -1;
	}
	wl_data_offer_receive(win->selection_offer, mime, fds[1]);
	close(fds[1]);
	wl_display_flush(win->display);

	int fl = fcntl(fds[0], F_GETFL, 0);
	if (fl >= 0) fcntl(fds[0], F_SETFL, fl | O_NONBLOCK);

	int32_t total = 0;
	for (int iters = 0; iters < 50 && total < max_len; ++iters) {
		struct pollfd pfd[2];
		pfd[0].fd = fds[0];
		pfd[0].events = POLLIN;
		pfd[0].revents = 0;
		pfd[1].fd = wl_display_get_fd(win->display);
		pfd[1].events = POLLIN;
		pfd[1].revents = 0;
		int rc = poll(pfd, 2, 10);
		if (rc < 0 && errno == EINTR) continue;
		if (pfd[1].revents & POLLIN) {
			wl_display_dispatch(win->display);
		}
		if (pfd[0].revents & (POLLIN | POLLHUP)) {
			ssize_t n = read(fds[0], buf + total, (size_t)(max_len - total));
			if (n > 0) {
				total += (int32_t)n;
			} else if (n == 0) {
				break;
			} else if (errno != EAGAIN && errno != EWOULDBLOCK) {
				break;
			}
		} else if (rc == 0 && iters > 15) {
			break;
		}
	}
	close(fds[0]);
	return total;
}

void witty_wl_wakeup(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || win->wakeup_efd < 0) return;
	uint64_t one = 1;
	ssize_t unused = write(win->wakeup_efd, &one, sizeof(one));
	(void)unused;
}

int witty_wl_poll_step(void *win_ptr, int32_t timeout_ms) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->display) return -1;

	while (wl_display_prepare_read(win->display) != 0) {
		if (wl_display_dispatch_pending(win->display) < 0) {
			return -1;
		}
	}
	if (wl_display_flush(win->display) < 0 && errno != EAGAIN) {
		wl_display_cancel_read(win->display);
		return -1;
	}

	struct pollfd fds[3];
	nfds_t nfds = 0;
	int wl_slot = (int)nfds;
	fds[nfds++] = (struct pollfd){ .fd = wl_display_get_fd(win->display), .events = POLLIN, .revents = 0 };
	int wake_slot = -1;
	if (win->wakeup_efd >= 0) {
		wake_slot = (int)nfds;
		fds[nfds++] = (struct pollfd){ .fd = win->wakeup_efd, .events = POLLIN, .revents = 0 };
	}
	int rep_slot = -1;
	if (win->repeat_timer_fd >= 0) {
		rep_slot = (int)nfds;
		fds[nfds++] = (struct pollfd){ .fd = win->repeat_timer_fd, .events = POLLIN, .revents = 0 };
	}

	int pr = poll(fds, nfds, timeout_ms);
	if (pr < 0) {
		int saved = errno;
		wl_display_cancel_read(win->display);
		return saved == EINTR ? 0 : -1;
	}

	if (fds[wl_slot].revents & POLLIN) {
		if (wl_display_read_events(win->display) < 0) {
			return -1;
		}
	} else {
		wl_display_cancel_read(win->display);
	}
	if (fds[wl_slot].revents & (POLLERR | POLLHUP)) {
		return -1;
	}

	if (wl_display_dispatch_pending(win->display) < 0) {
		return -1;
	}

	int result = 0;
	if (wake_slot >= 0 && (fds[wake_slot].revents & POLLIN)) {
		uint64_t val = 0;
		while (read(win->wakeup_efd, &val, sizeof(val)) > 0) {}
		result = 1;
	}
	if (rep_slot >= 0 && (fds[rep_slot].revents & POLLIN)) {
		uint64_t expirations = 0;
		if (read(win->repeat_timer_fd, &expirations, sizeof(expirations)) > 0 && win->repeat_active) {
			witty_dispatch_xkb_key(win, win->repeat_keycode, win->repeat_xkb_code, WITTY_XKB_KEY_DOWN, true);
		}
	}
	return result;
}

bool witty_wl_has_fractional_scale(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->fractional_scale != NULL;
}

bool witty_wl_has_text_input(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->text_input != NULL;
}

bool witty_wl_frame_pending(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->frame_cb != NULL;
}

#endif /* __linux__ */
