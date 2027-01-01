#ifdef __linux__
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif

#include "sw_wayland.h"
#include "proto/witty_proto_remap.h"
#include "proto/witty_layer_shell_remap.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <linux/falloc.h>
#include <poll.h>
#include <signal.h>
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
#include "proto/primary-selection-unstable-v1-client-protocol.h"
#include "proto/xdg-activation-v1-client-protocol.h"
#include "proto/ext-background-effect-v1-client-protocol.h"
#include "proto/tearing-control-v1-client-protocol.h"
#include "proto/presentation-time-client-protocol.h"
#include "proto/color-management-v1-client-protocol.h"
#include "proto/wlr-layer-shell-unstable-v1-client-protocol.h"

#include "proto/cursor-shape-v1-protocol.c"
#include "proto/fractional-scale-v1-protocol.c"
#include "proto/tablet-unstable-v2-protocol.c"
#include "proto/text-input-unstable-v3-protocol.c"
#include "proto/viewporter-protocol.c"
#include "proto/xdg-decoration-unstable-v1-protocol.c"
#include "proto/xdg-shell-protocol.c"
#include "proto/primary-selection-unstable-v1-protocol.c"
#include "proto/xdg-activation-v1-protocol.c"
#include "proto/ext-background-effect-v1-protocol.c"
#include "proto/tearing-control-v1-protocol.c"
#include "proto/presentation-time-protocol.c"
#include "proto/color-management-v1-protocol.c"
#include "proto/wlr-layer-shell-unstable-v1-protocol.c"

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

typedef struct WittyWlDisplay WittyWlDisplay;

typedef struct WittyWlWindow {
	WittyWlDisplay *disp;
	bool owns_display;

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
	int slot_count;
	int next_slot;
	int front_slot;

	/* Sparse memfd ring for zero-copy vertical scroll frames */
	WittyWlSparseScrollPool sparse_pool;
	struct wl_shm_pool *sparse_shm_pool;
	WittyWlShmSlot sparse_slots[2];
	int sparse_next_slot;
	bool sparse_opaque;
	bool front_is_sparse;
	const uint32_t *front_pixels;

	/* Per-window protocol extensions (#109) */
	struct ext_background_effect_surface_v1 *bg_effect_surface;
	struct wp_tearing_control_v1 *tearing_ctrl;
	struct wp_presentation_feedback *pres_feedback;
	uint64_t last_pres_ns;
	uint32_t last_pres_refresh_ns;
	uint32_t last_pres_flags;
	bool bg_blur_enabled;
	bool tearing_enabled;

	bool configured;
	bool activated;
	bool fullscreen;
	bool maximized;
	bool closed;
	bool pointer_inside;
	bool cursor_visible;
	bool opaque_region_set;
	bool opaque_wanted;
	int32_t opaque_region_w;
	int32_t opaque_region_h;
	int32_t logical_w;
	int32_t logical_h;
	double frac_scale;
	uint32_t last_cursor_shape;

	/* Per-window IME cursor rectangle and pending state */
	bool ime_enabled;
	char *ime_pending_preedit;
	int32_t ime_pending_preedit_len;
	char *ime_pending_commit;
	int32_t ime_pending_commit_len;
	int32_t ime_rect_x;
	int32_t ime_rect_y;
	int32_t ime_rect_w;
	int32_t ime_rect_h;

	/* A window has exactly one role, xdg_toplevel or layer_surface.
	 * Both use the same wl_surface for rendering, scaling and input. */
	struct zwlr_layer_surface_v1 *layer_surf;
	bool layer_on_demand;
	bool layer_has_focused;
	struct wl_callback *layer_focus_sync;

	WittyWlCallbacks cbs;
} WittyWlWindow;

struct WittyWlDisplay {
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
	struct zwp_primary_selection_device_manager_v1 *primary_sel_mgr;
	struct xdg_activation_v1 *xdg_activation;
	struct ext_background_effect_manager_v1 *bg_effect_mgr;
	struct wp_tearing_control_manager_v1 *tearing_mgr;
	struct wp_presentation *presentation;
	struct wp_color_manager_v1 *color_mgr;
	struct zwlr_layer_shell_v1 *layer_shell;

	struct wl_seat *seat;
	struct wl_keyboard *keyboard;
	struct wl_pointer *pointer;
	struct wp_cursor_shape_device_v1 *cursor_shape_dev;
	struct zwp_text_input_v3 *text_input;
	struct wl_data_device *data_device;
	struct wl_data_offer *pending_offer;
	struct wl_data_offer *selection_offer;
	struct wl_data_offer *dnd_offer;
	bool pending_offer_has_utf8;
	bool pending_offer_has_text;
	bool pending_offer_has_uri;
	bool selection_offer_has_utf8;
	bool selection_offer_has_text;
	bool dnd_offer_has_uri;
	bool dnd_offer_has_utf8;
	bool dnd_offer_has_text;
	uint32_t dnd_serial;
	struct wl_data_source *data_source;
	char *clip_data;
	int32_t clip_len;

	struct zwp_primary_selection_device_v1 *primary_dev;
	struct zwp_primary_selection_offer_v1 *pending_primary_offer;
	struct zwp_primary_selection_offer_v1 *primary_offer;
	bool pending_primary_has_utf8;
	bool pending_primary_has_text;
	bool primary_has_utf8;
	bool primary_has_text;
	struct zwp_primary_selection_source_v1 *primary_source;
	char *primary_data;
	int32_t primary_len;

	WittyWlWindow *dnd_target;

	uint32_t pres_clock_id;
	bool bg_effect_blur_cap;
	bool color_mgr_ready;
	uint32_t color_mgr_features;
	char *activation_token_result;
	bool activation_token_done;

	WittyWlOutputEntry *outputs;
	size_t output_count;
	size_t output_cap;

	/* Window registry sharing this single wl_display connection. */
	WittyWlWindow **windows;
	size_t window_count;
	size_t window_cap;
	WittyWlWindow *kbd_focus;
	WittyWlWindow *ptr_focus;
	WittyWlWindow *ime_focus;
	int32_t int_scale;
	int32_t refresh_mhz;
	uint32_t pointer_serial;
	uint32_t seat_serial;

	/* XKB & key repeat */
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

	int wakeup_efd;
	int ipc_fd;
};

static volatile sig_atomic_t g_witty_wl_term_pending = 0;
static volatile sig_atomic_t g_witty_wl_term_efd = -1;

static void witty_wl_term_handler(int sig) {
	(void)sig;
	int saved_errno = errno;
	g_witty_wl_term_pending = 1;
	int efd = (int)g_witty_wl_term_efd;
	if (efd >= 0) {
		uint64_t one = 1;
		ssize_t unused = write(efd, &one, sizeof(one));
		(void)unused;
	}
	errno = saved_errno;
}

bool witty_wl_display_term_signal_install(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	g_witty_wl_term_pending = 0;
	g_witty_wl_term_efd = (disp && disp->wakeup_efd >= 0) ? (sig_atomic_t)disp->wakeup_efd : -1;
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = witty_wl_term_handler;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = SA_RESTART;
	bool ok = true;
	if (sigaction(SIGINT, &sa, NULL) != 0) ok = false;
	if (sigaction(SIGTERM, &sa, NULL) != 0) ok = false;
	return ok;
}

void witty_wl_display_term_signal_uninstall(void) {
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = SIG_DFL;
	sigemptyset(&sa.sa_mask);
	(void)sigaction(SIGINT, &sa, NULL);
	(void)sigaction(SIGTERM, &sa, NULL);
	g_witty_wl_term_efd = -1;
	g_witty_wl_term_pending = 0;
}

bool witty_wl_display_term_signal_take_pending(void) {
	if (g_witty_wl_term_pending != 0) {
		g_witty_wl_term_pending = 0;
		return true;
	}
	return false;
}

static WittyWlWindow *witty_wl_find_window_by_surface(WittyWlDisplay *disp, struct wl_surface *surface) {
	if (!disp || !surface) return NULL;
	for (size_t i = 0; i < disp->window_count; ++i) {
		if (disp->windows[i] && disp->windows[i]->surface == surface) {
			return disp->windows[i];
		}
	}
	return NULL;
}

static bool witty_wl_register_window(WittyWlDisplay *disp, WittyWlWindow *win) {
	if (!disp || !win) return false;
	if (disp->window_count == disp->window_cap) {
		size_t new_cap = disp->window_cap > 0 ? disp->window_cap * 2 : 8;
		WittyWlWindow **next = (WittyWlWindow **)realloc(disp->windows, new_cap * sizeof(WittyWlWindow *));
		if (!next) return false;
		disp->windows = next;
		disp->window_cap = new_cap;
	}
	disp->windows[disp->window_count++] = win;
	return true;
}

static void witty_wl_unregister_window(WittyWlDisplay *disp, WittyWlWindow *win) {
	if (!disp || !win) return;
	for (size_t i = 0; i < disp->window_count; ++i) {
		if (disp->windows[i] == win) {
			if (i + 1 < disp->window_count) {
				memmove(&disp->windows[i], &disp->windows[i + 1],
					(disp->window_count - (i + 1)) * sizeof(WittyWlWindow *));
			}
			--disp->window_count;
			break;
		}
	}
}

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

static uint32_t witty_hash_row_u32(const uint32_t *row, uint32_t width) {
	/* Fast strided FNV-1a row signature; always confirmed by exact memcmp. */
	uint32_t h = 2166136261u;
	uint32_t step = width > 64u ? (width / 64u) : 1u;
	for (uint32_t x = 0; x < width; x += step) {
		h ^= row[x];
		h *= 16777619u;
	}
	if (width > 0) {
		h ^= row[width - 1];
		h *= 16777619u;
	}
	return h;
}

int32_t witty_wl_detect_vertical_scroll(const uint32_t *prev, const uint32_t *next, uint32_t width, uint32_t height) {
	if (!prev || !next || width == 0 || height < 4) {
		return 0;
	}
	uint32_t max_shift = height / 2;
	if (max_shift == 0) return 0;
	uint32_t *hp = (uint32_t *)malloc((size_t)height * sizeof(uint32_t));
	uint32_t *hn = (uint32_t *)malloc((size_t)height * sizeof(uint32_t));
	if (!hp || !hn) {
		free(hp);
		free(hn);
		return 0;
	}
	for (uint32_t y = 0; y < height; ++y) {
		hp[y] = witty_hash_row_u32(prev + (size_t)y * width, width);
		hn[y] = witty_hash_row_u32(next + (size_t)y * width, width);
	}
	const size_t row_bytes = (size_t)width * sizeof(uint32_t);
	int32_t found = 0;
	for (uint32_t shift = 1; shift < max_shift; ++shift) {
		uint32_t overlap = height - shift;
		bool match = true;
		for (uint32_t y = 0; y < overlap; ++y) {
			if (hn[y] != hp[y + shift]) {
				match = false;
				break;
			}
		}
		if (match) {
			if (memcmp(next, prev + (size_t)shift * width, (size_t)overlap * row_bytes) == 0) {
				found = (int32_t)shift;
				break;
			}
		}
	}
	free(hp);
	free(hn);
	return found;
}

bool witty_wl_sparse_pool_init(WittyWlSparseScrollPool *pool, uint32_t width, uint32_t height, size_t pool_bytes) {
	if (!pool || width == 0 || height == 0) return false;
	memset(pool, 0, sizeof(*pool));
	pool->fd = -1;
	long pg = sysconf(_SC_PAGESIZE);
	size_t page_size = (pg > 0) ? (size_t)pg : 4096u;
	if (width > 16384u || height > 16384u) return false;
	size_t stride = (size_t)width * sizeof(uint32_t);
	if ((size_t)height > SIZE_MAX / stride) return false;
	size_t frame_bytes = stride * (size_t)height;
	if (frame_bytes > SIZE_MAX - page_size) return false;
	size_t aligned_frame = (frame_bytes + page_size - 1u) & ~(page_size - 1u);
	if (aligned_frame > SIZE_MAX / 8u) return false;
	if (pool_bytes < aligned_frame * 2u) {
		pool_bytes = aligned_frame * 8u;
	}
	if (pool_bytes > SIZE_MAX - page_size) return false;
	pool_bytes = (pool_bytes + page_size - 1u) & ~(page_size - 1u);
	int fd = witty_wl_create_shm_fd(pool_bytes);
	if (fd < 0) return false;
	void *map = mmap(NULL, pool_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (map == MAP_FAILED) {
		close(fd);
		return false;
	}
	pool->fd = fd;
	pool->map = (uint8_t *)map;
	pool->pool_bytes = pool_bytes;
	pool->page_size = page_size;
	pool->cur_offset = 0;
	pool->punched_up_to = 0;
	pool->width = width;
	pool->height = height;
	pool->stride = stride;
	pool->frame_bytes = frame_bytes;
	/* Probe FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE support once up front. */
	pool->hole_punch_ok = (fallocate(fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE, 0, (off_t)page_size) == 0);
	return true;
}

void witty_wl_sparse_pool_deinit(WittyWlSparseScrollPool *pool) {
	if (!pool) return;
	if (pool->map && pool->map != MAP_FAILED && pool->pool_bytes > 0) {
		munmap(pool->map, pool->pool_bytes);
	}
	if (pool->fd >= 0) {
		close(pool->fd);
	}
	memset(pool, 0, sizeof(*pool));
	pool->fd = -1;
}

uint32_t *witty_wl_sparse_pool_cur_pixels(const WittyWlSparseScrollPool *pool) {
	if (!pool || !pool->map) return NULL;
	return (uint32_t *)(pool->map + pool->cur_offset);
}

bool witty_wl_sparse_pool_scroll_up(WittyWlSparseScrollPool *pool, const uint32_t *next_frame, uint32_t scroll_rows) {
	if (!pool || !pool->map || !next_frame || scroll_rows == 0 || scroll_rows >= pool->height / 2) {
		return false;
	}
	size_t delta_bytes = (size_t)scroll_rows * pool->stride;
	size_t new_offset = pool->cur_offset + delta_bytes;
	if (new_offset + pool->frame_bytes > pool->pool_bytes) {
		if (pool->has_live_offset) {
			/* Compositor still holds an older buffer in this pool; caller falls back. */
			return false;
		}
		/* Wrap back to offset 0, copy frame once, and punch the unused tail. */
		memcpy(pool->map, next_frame, pool->frame_bytes);
		if (pool->hole_punch_ok) {
			size_t tail_start = (pool->frame_bytes + pool->page_size - 1u) & ~(pool->page_size - 1u);
			if (tail_start < pool->pool_bytes) {
				if (fallocate(pool->fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE,
						(off_t)tail_start, (off_t)(pool->pool_bytes - tail_start)) == 0) {
					pool->hole_punches++;
				}
			}
		}
		pool->cur_offset = 0;
		pool->punched_up_to = 0;
		pool->wraps++;
		return true;
	}

	/* Zero-copy scroll: advance offset, copy ONLY newly exposed bottom rows,
	 * and punch reclaimed full pages behind cur_offset (never touching a live buffer). */
	size_t exposed_rows = (size_t)scroll_rows;
	size_t kept_bytes = (size_t)(pool->height - scroll_rows) * pool->stride;
	const uint8_t *src_bottom = (const uint8_t *)next_frame + kept_bytes;
	uint8_t *dst_bottom = pool->map + new_offset + kept_bytes;
	memcpy(dst_bottom, src_bottom, exposed_rows * pool->stride);

	if (pool->hole_punch_ok) {
		size_t safe_end = new_offset;
		if (pool->has_live_offset && pool->live_offset < safe_end) {
			safe_end = pool->live_offset;
		}
		size_t punch_end = safe_end & ~(pool->page_size - 1u);
		if (punch_end > pool->punched_up_to) {
			if (fallocate(pool->fd, FALLOC_FL_PUNCH_HOLE | FALLOC_FL_KEEP_SIZE,
					(off_t)pool->punched_up_to, (off_t)(punch_end - pool->punched_up_to)) == 0) {
				pool->punched_up_to = punch_end;
				pool->hole_punches++;
			}
		}
	}
	pool->cur_offset = new_offset;
	pool->zero_copy_scrolls++;
	return true;
}

static uint16_t witty_xkb_mods_mask(const WittyWlDisplay *disp) {
	if (!disp->xkb_state || !g_xkb.ready) {
		return 0;
	}
	uint16_t mods = 0;
	if (disp->mod_shift != UINT32_MAX && g_xkb.state_mod_index_is_active(disp->xkb_state, disp->mod_shift, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 1u;
	if (disp->mod_ctrl != UINT32_MAX && g_xkb.state_mod_index_is_active(disp->xkb_state, disp->mod_ctrl, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 2u;
	if (disp->mod_alt != UINT32_MAX && g_xkb.state_mod_index_is_active(disp->xkb_state, disp->mod_alt, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 4u;
	if (disp->mod_super != UINT32_MAX && g_xkb.state_mod_index_is_active(disp->xkb_state, disp->mod_super, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 8u;
	if (disp->mod_caps != UINT32_MAX && g_xkb.state_mod_index_is_active(disp->xkb_state, disp->mod_caps, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 16u;
	if (disp->mod_num != UINT32_MAX && g_xkb.state_mod_index_is_active(disp->xkb_state, disp->mod_num, WITTY_XKB_STATE_MODS_EFFECTIVE) > 0) mods |= 32u;
	return mods;
}

static void witty_stop_repeat(WittyWlDisplay *disp) {
	disp->repeat_active = false;
	if (disp->repeat_timer_fd >= 0) {
		struct itimerspec its = {0};
		timerfd_settime(disp->repeat_timer_fd, 0, &its, NULL);
	}
}

static void witty_start_repeat(WittyWlDisplay *disp, uint32_t keycode, uint32_t xkb_code) {
	if (disp->repeat_timer_fd < 0 || disp->repeat_rate <= 0) {
		return;
	}
	disp->repeat_active = true;
	disp->repeat_keycode = keycode;
	disp->repeat_xkb_code = xkb_code;
	int64_t interval_ns = 1000000000LL / (int64_t)disp->repeat_rate;
	int64_t delay_ns = (int64_t)(disp->repeat_delay > 0 ? disp->repeat_delay : 400) * 1000000LL;
	struct itimerspec its = {0};
	its.it_value.tv_sec = delay_ns / 1000000000LL;
	its.it_value.tv_nsec = delay_ns % 1000000000LL;
	its.it_interval.tv_sec = interval_ns / 1000000000LL;
	its.it_interval.tv_nsec = interval_ns % 1000000000LL;
	timerfd_settime(disp->repeat_timer_fd, 0, &its, NULL);
}

static void witty_dispatch_xkb_key(WittyWlDisplay *disp, uint32_t keycode, uint32_t xkb_code, uint32_t state, bool is_repeat) {
	WittyWlWindow *win = disp->kbd_focus;
	if (!win || !win->cbs.on_key || !disp->xkb_state || !disp->xkb_keymap || !g_xkb.ready) {
		return;
	}
	xkb_keysym_t keysym = g_xkb.state_key_get_one_sym(disp->xkb_state, xkb_code);
	char utf8[64];
	int utf8_len = 0;
	if (state == WITTY_XKB_KEY_DOWN) {
		utf8_len = g_xkb.state_key_get_utf8(disp->xkb_state, xkb_code, utf8, sizeof(utf8));
		if (utf8_len < 0) utf8_len = 0;
		if (utf8_len >= (int)sizeof(utf8)) utf8_len = (int)sizeof(utf8) - 1;
		utf8[utf8_len] = '\0';
	} else {
		utf8[0] = '\0';
	}

	uint16_t mods = witty_xkb_mods_mask(disp);
	uint16_t consumed = 0;
	if (g_xkb.state_key_get_consumed_mods2 && utf8_len > 0) {
		xkb_mod_mask_t cm = g_xkb.state_key_get_consumed_mods2(disp->xkb_state, xkb_code, WITTY_XKB_CONSUMED_MODE_GTK);
		if (disp->mod_shift != UINT32_MAX && (cm & (1u << disp->mod_shift))) consumed |= 1u;
		if (disp->mod_ctrl != UINT32_MAX && (cm & (1u << disp->mod_ctrl))) consumed |= 2u;
		if (disp->mod_alt != UINT32_MAX && (cm & (1u << disp->mod_alt))) consumed |= 4u;
		if (disp->mod_super != UINT32_MAX && (cm & (1u << disp->mod_super))) consumed |= 8u;
	}

	uint32_t unshifted_cp = 0;
	if (g_xkb.state_key_get_layout && g_xkb.keymap_key_get_syms_by_level && g_xkb.keysym_to_utf32) {
		xkb_layout_index_t layout = g_xkb.state_key_get_layout(disp->xkb_state, xkb_code);
		const xkb_keysym_t *syms = NULL;
		if (g_xkb.keymap_key_get_syms_by_level(disp->xkb_keymap, xkb_code, layout, 0, &syms) > 0 && syms) {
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
static void witty_destroy_sparse_shm(WittyWlWindow *win) {
	for (int i = 0; i < 2; ++i) {
		if (win->sparse_slots[i].buffer) {
			wl_proxy_set_user_data((struct wl_proxy *)win->sparse_slots[i].buffer, NULL);
			wl_buffer_destroy(win->sparse_slots[i].buffer);
			win->sparse_slots[i].buffer = NULL;
		}
		win->sparse_slots[i].pixels = NULL;
		win->sparse_slots[i].busy = false;
	}
	if (win->sparse_shm_pool) {
		wl_shm_pool_destroy(win->sparse_shm_pool);
		win->sparse_shm_pool = NULL;
	}
	if (win->sparse_pool.map || win->sparse_pool.fd >= 0) {
		witty_wl_sparse_pool_deinit(&win->sparse_pool);
	}
	win->sparse_pool.fd = -1;
	win->sparse_next_slot = 0;
	if (win->front_is_sparse) {
		win->front_is_sparse = false;
		win->front_pixels = NULL;
	}
}

static bool witty_ensure_sparse_shm(WittyWlWindow *win, uint32_t width, uint32_t height, bool opaque) {
	if (!win->disp || !win->disp->shm || width == 0 || height == 0) {
		return false;
	}
	if (win->sparse_shm_pool && win->sparse_pool.width == width && win->sparse_pool.height == height && win->sparse_opaque == opaque) {
		return true;
	}
	witty_destroy_sparse_shm(win);
	if (!witty_wl_sparse_pool_init(&win->sparse_pool, width, height, 0)) {
		return false;
	}
	if (win->sparse_pool.pool_bytes > (size_t)INT32_MAX) {
		witty_wl_sparse_pool_deinit(&win->sparse_pool);
		return false;
	}
	struct wl_shm_pool *pool = wl_shm_create_pool(win->disp->shm, win->sparse_pool.fd, (int32_t)win->sparse_pool.pool_bytes);
	if (!pool) {
		witty_wl_sparse_pool_deinit(&win->sparse_pool);
		return false;
	}
	win->sparse_shm_pool = pool;
	win->sparse_opaque = opaque;
	win->sparse_next_slot = 0;
	return true;
}

static void witty_destroy_shm(WittyWlWindow *win) {
	witty_destroy_sparse_shm(win);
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
	win->sparse_pool.fd = -1;
	}
	win->shm_width = 0;
	win->shm_height = 0;
	win->slot_count = 0;
	win->next_slot = 0;
	win->front_slot = -1;
	win->front_pixels = NULL;
	win->front_is_sparse = false;
}

static bool witty_ensure_shm(WittyWlWindow *win, uint32_t width, uint32_t height, bool opaque) {
	if (!win || !win->disp || !win->disp->shm || width == 0 || height == 0) {
		return false;
	}
	if (win->shm_pool && win->shm_width == width && win->shm_height == height && win->shm_opaque == opaque) {
		return true;
	}
	witty_destroy_shm(win);

	size_t stride = (size_t)width * sizeof(uint32_t);
	size_t slot_bytes = stride * (size_t)height;
	if (slot_bytes == 0 || slot_bytes > (size_t)INT32_MAX) {
		return false;
	}
	/* Start with a single wl_shm slot and grow lazily to double buffering only
	 * when the compositor holds slot 0 across a frame boundary. */
	size_t total_bytes = slot_bytes;
	int fd = witty_wl_create_shm_fd(total_bytes);
	if (fd < 0) {
		return false;
	}
	void *map = mmap(NULL, total_bytes, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
	if (map == MAP_FAILED) {
		close(fd);
		return false;
	}
	struct wl_shm_pool *pool = wl_shm_create_pool(win->disp->shm, fd, (int32_t)total_bytes);
	if (!pool) {
		munmap(map, total_bytes);
		close(fd);
		return false;
	}
	uint32_t fmt = opaque ? WL_SHM_FORMAT_XRGB8888 : WL_SHM_FORMAT_ARGB8888;
	win->slots[0].buffer = wl_shm_pool_create_buffer(pool, 0, (int32_t)width, (int32_t)height, (int32_t)stride, fmt);
	if (!win->slots[0].buffer) {
		wl_shm_pool_destroy(pool);
		munmap(map, total_bytes);
		close(fd);
		return false;
	}
	wl_buffer_add_listener(win->slots[0].buffer, &witty_wl_buffer_listener, &win->slots[0]);
	win->slots[0].pixels = (uint32_t *)map;
	win->slots[0].busy = false;
	win->slots[0].needs_full_sync = true;
	win->slots[1] = (WittyWlShmSlot){ .buffer = NULL, .pixels = NULL, .busy = false, .needs_full_sync = true };
	win->shm_fd = fd;
	win->shm_map = map;
	win->shm_map_size = total_bytes;
	win->shm_pool = pool;
	win->shm_width = width;
	win->shm_height = height;
	win->shm_opaque = opaque;
	win->slot_count = 1;
	win->next_slot = 0;
	win->front_slot = -1;
	return true;
}

static bool witty_ensure_second_shm_slot(WittyWlWindow *win) {
	if (!win || !win->shm_pool || win->shm_fd < 0 || !win->shm_map) {
		return false;
	}
	if (win->slot_count >= 2) {
		return true;
	}
	size_t stride = (size_t)win->shm_width * sizeof(uint32_t);
	size_t slot_bytes = stride * (size_t)win->shm_height;
	size_t new_total = slot_bytes * 2;
	if (slot_bytes == 0 || new_total / 2 != slot_bytes || new_total > (size_t)INT32_MAX) {
		return false;
	}
	if (ftruncate(win->shm_fd, (off_t)new_total) != 0) {
		return false;
	}
	void *new_map = mremap(win->shm_map, win->shm_map_size, new_total, MREMAP_MAYMOVE);
	if (new_map == MAP_FAILED) {
		return false;
	}
	win->shm_map = new_map;
	win->shm_map_size = new_total;
	win->slots[0].pixels = (uint32_t *)new_map;
	wl_shm_pool_resize(win->shm_pool, (int32_t)new_total);
	uint32_t fmt = win->shm_opaque ? WL_SHM_FORMAT_XRGB8888 : WL_SHM_FORMAT_ARGB8888;
	struct wl_buffer *buf1 = wl_shm_pool_create_buffer(win->shm_pool, (int32_t)slot_bytes, (int32_t)win->shm_width, (int32_t)win->shm_height, (int32_t)stride, fmt);
	if (!buf1) {
		return false;
	}
	wl_buffer_add_listener(buf1, &witty_wl_buffer_listener, &win->slots[1]);
	win->slots[1].buffer = buf1;
	win->slots[1].pixels = (uint32_t *)((uint8_t *)new_map + slot_bytes);
	win->slots[1].busy = false;
	win->slots[1].needs_full_sync = true;
	win->slot_count = 2;
	return true;
}

/* --- wl_output listener --- */
static void wl_output_handle_geometry(void *data, struct wl_output *output, int32_t x, int32_t y, int32_t pw, int32_t ph, int32_t subpixel, const char *make, const char *model, int32_t transform) {
	(void)data; (void)output; (void)x; (void)y; (void)pw; (void)ph; (void)subpixel; (void)make; (void)model; (void)transform;
}
static void wl_output_handle_mode(void *data, struct wl_output *output, uint32_t flags, int32_t width, int32_t height, int32_t refresh) {
	(void)output; (void)width; (void)height;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if ((flags & WL_OUTPUT_MODE_CURRENT) && refresh > 0) {
		disp->refresh_mhz = refresh;
		for (size_t i = 0; i < disp->window_count; ++i) {
			WittyWlWindow *win = disp->windows[i];
			if (win && win->cbs.on_output_refresh) {
				win->cbs.on_output_refresh(win->cbs.user_data, refresh);
			}
		}
	}
}
static void wl_output_handle_done(void *data, struct wl_output *output) {
	(void)data; (void)output;
}
static void wl_output_handle_scale(void *data, struct wl_output *output, int32_t factor) {
	(void)output;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (factor > 0) {
		disp->int_scale = factor;
		for (size_t i = 0; i < disp->window_count; ++i) {
			WittyWlWindow *win = disp->windows[i];
			if (win && !win->fractional_scale && win->cbs.on_scale) {
				win->cbs.on_scale(win->cbs.user_data, (double)factor);
			}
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
	witty_wl_set_opaque(win, win->opaque_wanted);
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
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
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
		if (!disp->xkb_ctx) {
			disp->xkb_ctx = g_xkb.context_new(0);
		}
		if (disp->xkb_ctx) {
			struct xkb_keymap *km = g_xkb.keymap_new_from_string(disp->xkb_ctx, map_str, WITTY_XKB_KEYMAP_FORMAT_TEXT_V1, 0);
			if (km) {
				struct xkb_state *st = g_xkb.state_new(km);
				if (st) {
					if (disp->xkb_state) g_xkb.state_unref(disp->xkb_state);
					if (disp->xkb_keymap) g_xkb.keymap_unref(disp->xkb_keymap);
					disp->xkb_keymap = km;
					disp->xkb_state = st;
					disp->mod_shift = g_xkb.keymap_mod_get_index(km, "Shift");
					disp->mod_ctrl = g_xkb.keymap_mod_get_index(km, "Control");
					disp->mod_alt = g_xkb.keymap_mod_get_index(km, "Mod1");
					disp->mod_super = g_xkb.keymap_mod_get_index(km, "Mod4");
					disp->mod_caps = g_xkb.keymap_mod_get_index(km, "Lock");
					disp->mod_num = g_xkb.keymap_mod_get_index(km, "Mod2");
				} else {
					g_xkb.keymap_unref(km);
				}
			}
		}
	}
	munmap(map_str, size);
}

static void witty_layer_publish_focus(WittyWlWindow *win, bool focused) {
	win->activated = focused;
	if (win->cbs.on_configure) {
		win->cbs.on_configure(win->cbs.user_data, win->logical_w, win->logical_h, focused, false, false);
	}
}

static void witty_layer_focus_done(void *data, struct wl_callback *cb, uint32_t serial) {
	(void)serial;
	WittyWlWindow *win = data;
	wl_callback_destroy(cb);
	win->layer_focus_sync = NULL;
	if (win->closed || win->disp->kbd_focus != win) return;
	win->layer_has_focused = true;
	witty_layer_publish_focus(win, true);
}

static const struct wl_callback_listener layer_focus_listener = {
	.done = witty_layer_focus_done,
};

static void witty_layer_focus(WittyWlWindow *win, bool focused) {
	if (!win || !win->layer_surf || win->closed || win->layer_focus_sync) return;
	if (focused && win->layer_on_demand && !win->layer_has_focused) {
		/* Sway can immediately return focus to the prior toplevel on this
		 * commit. Publish only sustained focus, otherwise autohide fires
		 * at map time and subsequent shortcuts can refocus indefinitely. */
		zwlr_layer_surface_v1_set_keyboard_interactivity(win->layer_surf,
			ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_ON_DEMAND);
		wl_surface_commit(win->surface);
		win->layer_focus_sync = wl_display_sync(win->disp->display);
		if (win->layer_focus_sync) {
			wl_callback_add_listener(win->layer_focus_sync, &layer_focus_listener, win);
			return;
		}
	}
	witty_layer_publish_focus(win, focused);
}

static void wl_keyboard_handle_enter(void *data, struct wl_keyboard *kbd, uint32_t serial, struct wl_surface *surface, struct wl_array *keys) {
	(void)kbd; (void)keys;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	disp->seat_serial = serial;
	disp->kbd_focus = witty_wl_find_window_by_surface(disp, surface);
	witty_layer_focus(disp->kbd_focus, true);
}

static void wl_keyboard_handle_leave(void *data, struct wl_keyboard *kbd, uint32_t serial, struct wl_surface *surface) {
	(void)kbd; (void)serial;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *leaving = witty_wl_find_window_by_surface(disp, surface);
	if (!surface || leaving == disp->kbd_focus) {
		witty_layer_focus(disp->kbd_focus, false);
		witty_stop_repeat(disp);
		disp->kbd_focus = NULL;
	}
}

static void wl_keyboard_handle_key(void *data, struct wl_keyboard *kbd, uint32_t serial, uint32_t time, uint32_t key, uint32_t state) {
	(void)kbd; (void)time;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	disp->seat_serial = serial;
	uint32_t xkb_code = key + 8u;
	if (state == WL_KEYBOARD_KEY_STATE_PRESSED) {
		witty_dispatch_xkb_key(disp, key, xkb_code, WITTY_XKB_KEY_DOWN, false);
		if (disp->xkb_keymap && g_xkb.ready && g_xkb.keymap_key_repeats(disp->xkb_keymap, xkb_code)) {
			witty_start_repeat(disp, key, xkb_code);
		} else {
			witty_stop_repeat(disp);
		}
	} else {
		if (disp->repeat_active && disp->repeat_keycode == key) {
			witty_stop_repeat(disp);
		}
		witty_dispatch_xkb_key(disp, key, xkb_code, WITTY_XKB_KEY_UP, false);
	}
}

static void wl_keyboard_handle_modifiers(void *data, struct wl_keyboard *kbd, uint32_t serial, uint32_t mods_depressed, uint32_t mods_latched, uint32_t mods_locked, uint32_t group) {
	(void)kbd; (void)serial;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->xkb_state && g_xkb.ready) {
		g_xkb.state_update_mask(disp->xkb_state, mods_depressed, mods_latched, mods_locked, 0, 0, group);
	}
}

static void wl_keyboard_handle_repeat_info(void *data, struct wl_keyboard *kbd, int32_t rate, int32_t delay) {
	(void)kbd;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	disp->repeat_rate = rate;
	disp->repeat_delay = delay;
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
	(void)ptr;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = witty_wl_find_window_by_surface(disp, surface);
	disp->ptr_focus = win;
	disp->pointer_serial = serial;
	disp->seat_serial = serial;
	if (!win) return;
	win->pointer_inside = true;
	if (!win->cursor_visible) {
		wl_pointer_set_cursor(disp->pointer, serial, NULL, 0, 0);
	} else if (disp->cursor_shape_dev && win->last_cursor_shape > 0) {
		wp_cursor_shape_device_v1_set_shape(disp->cursor_shape_dev, serial, win->last_cursor_shape);
	}
	if (win->cbs.on_pointer_motion) {
		win->cbs.on_pointer_motion(win->cbs.user_data, wl_fixed_to_double(sx), wl_fixed_to_double(sy));
	}
}

static void wl_pointer_handle_leave(void *data, struct wl_pointer *ptr, uint32_t serial, struct wl_surface *surface) {
	(void)ptr; (void)serial;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = witty_wl_find_window_by_surface(disp, surface);
	if (!win) win = disp->ptr_focus;
	if (win) {
		win->pointer_inside = false;
		if (win->cbs.on_pointer_leave) {
			win->cbs.on_pointer_leave(win->cbs.user_data);
		}
	}
	if (!surface || win == disp->ptr_focus) {
		disp->ptr_focus = NULL;
	}
}

static void wl_pointer_handle_motion(void *data, struct wl_pointer *ptr, uint32_t time, wl_fixed_t sx, wl_fixed_t sy) {
	(void)ptr; (void)time;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = disp->ptr_focus;
	if (win && win->cbs.on_pointer_motion) {
		win->cbs.on_pointer_motion(win->cbs.user_data, wl_fixed_to_double(sx), wl_fixed_to_double(sy));
	}
}

static void wl_pointer_handle_button(void *data, struct wl_pointer *ptr, uint32_t serial, uint32_t time, uint32_t button, uint32_t state) {
	(void)ptr; (void)time;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	disp->seat_serial = serial;
	WittyWlWindow *win = disp->ptr_focus;
	if (win && win->cbs.on_pointer_button) {
		win->cbs.on_pointer_button(win->cbs.user_data, button, state == WL_POINTER_BUTTON_STATE_PRESSED);
	}
}

static void wl_pointer_handle_axis(void *data, struct wl_pointer *ptr, uint32_t time, uint32_t axis, wl_fixed_t value) {
	(void)ptr; (void)time;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = disp->ptr_focus;
	if (!win || !win->cbs.on_pointer_axis) return;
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
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = witty_wl_find_window_by_surface(disp, surface);
	disp->ime_focus = win;
	if (!win) return;
	win->ime_enabled = true;
	zwp_text_input_v3_enable(ti);
	zwp_text_input_v3_set_content_type(ti, ZWP_TEXT_INPUT_V3_CONTENT_HINT_NONE, ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_TERMINAL);
	zwp_text_input_v3_set_cursor_rectangle(ti, win->ime_rect_x, win->ime_rect_y, win->ime_rect_w, win->ime_rect_h);
	zwp_text_input_v3_commit(ti);
}

static void ti_handle_leave(void *data, struct zwp_text_input_v3 *ti, struct wl_surface *surface) {
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = witty_wl_find_window_by_surface(disp, surface);
	if (!win) win = disp->ime_focus;
	if (win) {
		win->ime_enabled = false;
		free(win->ime_pending_preedit); win->ime_pending_preedit = NULL; win->ime_pending_preedit_len = 0;
		free(win->ime_pending_commit); win->ime_pending_commit = NULL; win->ime_pending_commit_len = 0;
		if (win->cbs.on_ime_preedit) {
			win->cbs.on_ime_preedit(win->cbs.user_data, NULL, 0);
		}
	}
	disp->ime_focus = NULL;
	zwp_text_input_v3_disable(ti);
	zwp_text_input_v3_commit(ti);
}

static void ti_handle_preedit_string(void *data, struct zwp_text_input_v3 *ti, const char *text, int32_t cursor_begin, int32_t cursor_end) {
	(void)ti; (void)cursor_begin; (void)cursor_end;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = disp->ime_focus;
	if (!win) return;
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
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = disp->ime_focus;
	if (!win) return;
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
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	WittyWlWindow *win = disp->ime_focus;
	if (!win) return;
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

/* --- wl_data_device / wl_data_offer / wl_data_source (shared clipboard) --- */
static void data_offer_handle_offer(void *data, struct wl_data_offer *offer, const char *mime) {
	(void)offer;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (!mime) return;
	if (strcmp(mime, "text/plain;charset=utf-8") == 0) {
		disp->pending_offer_has_utf8 = true;
	} else if (strcmp(mime, "text/plain") == 0) {
		disp->pending_offer_has_text = true;
	} else if (strcmp(mime, "text/uri-list") == 0) {
		disp->pending_offer_has_uri = true;
	}
}
static void data_offer_handle_source_actions(void *data, struct wl_data_offer *offer, uint32_t actions) { (void)data; (void)offer; (void)actions; }
static void data_offer_handle_action(void *data, struct wl_data_offer *offer, uint32_t action) { (void)data; (void)offer; (void)action; }

static const struct wl_data_offer_listener witty_data_offer_listener = {
	.offer = data_offer_handle_offer,
	.source_actions = data_offer_handle_source_actions,
	.action = data_offer_handle_action,
};

static int witty_hex_digit(char c) {
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

int32_t witty_wl_format_uri_list_for_shell(const char *uri_list, int32_t len, char *out, int32_t out_cap) {
	if (!uri_list || len <= 0 || !out || out_cap <= 1) {
		return 0;
	}
	int32_t wpos = 0;
	int32_t i = 0;
	while (i < len) {
		int32_t line_start = i;
		while (i < len && uri_list[i] != '\n') ++i;
		int32_t line_end = i;
		if (i < len && uri_list[i] == '\n') ++i;
		while (line_end > line_start && (uri_list[line_end - 1] == '\r' || uri_list[line_end - 1] == ' ')) --line_end;
		while (line_start < line_end && uri_list[line_start] == ' ') ++line_start;
		if (line_start >= line_end || uri_list[line_start] == '#') continue;

		const char *line = uri_list + line_start;
		int32_t line_len = line_end - line_start;
		if (line_len >= 7 && strncmp(line, "file://", 7) == 0) {
			line += 7;
			line_len -= 7;
			if (line_len >= 10 && strncmp(line, "localhost/", 10) == 0) {
				line += 9;
				line_len -= 9;
			} else if (line_len == 0 || line[0] != '/') {
				/* Reject non-local file://host/path URIs. */
				continue;
			}
		}

		int32_t entry_start = wpos;
		bool overflowed = false;
		if (wpos > 0) {
			if (wpos + 1 >= out_cap) {
				break;
			}
			out[wpos++] = ' ';
		}
		if (wpos + 2 >= out_cap) {
			wpos = entry_start;
			break;
		}
		out[wpos++] = '\'';
		bool aborted = false;
		for (int32_t j = 0; j < line_len; ++j) {
			unsigned char ch = (unsigned char)line[j];
			if (ch == '%' && j + 2 < line_len) {
				int hi = witty_hex_digit(line[j + 1]);
				int lo = witty_hex_digit(line[j + 2]);
				if (hi >= 0 && lo >= 0) {
					ch = (unsigned char)((hi << 4) | lo);
					j += 2;
				}
			}
			if (ch == 0) {
				aborted = true;
				break;
			}
			if (ch == '\'') {
				if (wpos + 4 >= out_cap) {
					overflowed = true;
					break;
				}
				out[wpos++] = '\'';
				out[wpos++] = '\\';
				out[wpos++] = '\'';
				out[wpos++] = '\'';
			} else {
				if (wpos + 1 >= out_cap) {
					overflowed = true;
					break;
				}
				out[wpos++] = (char)ch;
			}
		}
		if (aborted) {
			out[0] = '\0';
			return 0;
		}
		if (overflowed || wpos + 1 >= out_cap) {
			wpos = entry_start;
			break;
		}
		out[wpos++] = '\'';
	}
	out[wpos] = '\0';
	return wpos;
}

static int32_t witty_wl_read_offer_pipe(struct wl_display *display, int read_fd, char *buf, int32_t max_len) {
	int fl = fcntl(read_fd, F_GETFL, 0);
	if (fl >= 0) fcntl(read_fd, F_SETFL, fl | O_NONBLOCK);
	int32_t total = 0;
	for (int iters = 0; iters < 50 && total < max_len; ++iters) {
		struct pollfd pfd[2];
		pfd[0].fd = read_fd;
		pfd[0].events = POLLIN;
		pfd[0].revents = 0;
		pfd[1].fd = wl_display_get_fd(display);
		pfd[1].events = POLLIN;
		pfd[1].revents = 0;
		int rc = poll(pfd, 2, 10);
		if (rc < 0 && errno == EINTR) continue;
		if (pfd[1].revents & POLLIN) {
			wl_display_dispatch(display);
		}
		if (pfd[0].revents & (POLLIN | POLLHUP)) {
			ssize_t n = read(read_fd, buf + total, (size_t)(max_len - total));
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
	return total;
}

static void data_device_handle_data_offer(void *data, struct wl_data_device *dev, struct wl_data_offer *offer) {
	(void)dev;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->pending_offer && disp->pending_offer != disp->selection_offer && disp->pending_offer != disp->dnd_offer) {
		wl_data_offer_destroy(disp->pending_offer);
	}
	disp->pending_offer = offer;
	disp->pending_offer_has_utf8 = false;
	disp->pending_offer_has_text = false;
	disp->pending_offer_has_uri = false;
	if (offer) {
		wl_data_offer_add_listener(offer, &witty_data_offer_listener, disp);
	}
}

static void data_device_handle_enter(void *data, struct wl_data_device *dev, uint32_t serial, struct wl_surface *s, wl_fixed_t x, wl_fixed_t y, struct wl_data_offer *id) {
	(void)dev; (void)x; (void)y;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->dnd_offer && disp->dnd_offer != id && disp->dnd_offer != disp->selection_offer) {
		wl_data_offer_destroy(disp->dnd_offer);
	}
	disp->dnd_offer = id;
	disp->dnd_target = witty_wl_find_window_by_surface(disp, s);
	disp->dnd_serial = serial;
	if (id && id == disp->pending_offer) {
		disp->dnd_offer_has_uri = disp->pending_offer_has_uri;
		disp->dnd_offer_has_utf8 = disp->pending_offer_has_utf8;
		disp->dnd_offer_has_text = disp->pending_offer_has_text;
		disp->pending_offer = NULL;
	} else {
		disp->dnd_offer_has_uri = false;
		disp->dnd_offer_has_utf8 = false;
		disp->dnd_offer_has_text = false;
	}
	if (disp->dnd_offer) {
		const char *accept_mime = disp->dnd_offer_has_uri
			? "text/uri-list"
			: (disp->dnd_offer_has_utf8 ? "text/plain;charset=utf-8" : (disp->dnd_offer_has_text ? "text/plain" : NULL));
		wl_data_offer_accept(disp->dnd_offer, serial, accept_mime);
		if (wl_data_offer_get_version(disp->dnd_offer) >= WL_DATA_OFFER_SET_ACTIONS_SINCE_VERSION) {
			wl_data_offer_set_actions(disp->dnd_offer, WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY, WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
		}
	}
}

static void data_device_handle_leave(void *data, struct wl_data_device *dev) {
	(void)dev;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->dnd_offer && disp->dnd_offer != disp->selection_offer) {
		wl_data_offer_destroy(disp->dnd_offer);
	}
	disp->dnd_offer = NULL;
	disp->dnd_target = NULL;
	disp->dnd_offer_has_uri = false;
	disp->dnd_offer_has_utf8 = false;
	disp->dnd_offer_has_text = false;
}

static void data_device_handle_motion(void *data, struct wl_data_device *dev, uint32_t t, wl_fixed_t x, wl_fixed_t y) {
	(void)data; (void)dev; (void)t; (void)x; (void)y;
}

static void data_device_handle_drop(void *data, struct wl_data_device *dev) {
	(void)dev;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (!disp->dnd_offer) return;
	WittyWlWindow *target = disp->dnd_target ? disp->dnd_target : (disp->window_count > 0 ? disp->windows[0] : NULL);
	const char *mime = NULL;
	bool is_uri = false;
	if (disp->dnd_offer_has_uri) {
		mime = "text/uri-list";
		is_uri = true;
	} else if (disp->dnd_offer_has_utf8) {
		mime = "text/plain;charset=utf-8";
	} else if (disp->dnd_offer_has_text) {
		mime = "text/plain";
	}
	if (mime && target && target->cbs.on_drop_text) {
		int fds[2] = {-1, -1};
		if (pipe2(fds, O_CLOEXEC) == 0) {
			wl_data_offer_receive(disp->dnd_offer, mime, fds[1]);
			close(fds[1]);
			wl_display_flush(disp->display);
			const size_t dnd_buf_cap = 65536;
			char *raw = (char *)malloc(dnd_buf_cap);
			if (!raw) {
				close(fds[0]);
			} else {
				int32_t n = witty_wl_read_offer_pipe(disp->display, fds[0], raw, (int32_t)(dnd_buf_cap - 1));
				close(fds[0]);
				if (n > 0) {
					raw[n] = '\0';
					if (is_uri) {
						char *quoted = (char *)malloc(dnd_buf_cap);
						if (quoted) {
							int32_t qlen = witty_wl_format_uri_list_for_shell(raw, n, quoted, (int32_t)dnd_buf_cap);
							if (qlen > 0) {
								target->cbs.on_drop_text(target->cbs.user_data, quoted, qlen);
							}
							free(quoted);
						}
					} else {
						target->cbs.on_drop_text(target->cbs.user_data, raw, n);
					}
				}
				free(raw);
			}
		}
	}
	if (wl_data_offer_get_version(disp->dnd_offer) >= WL_DATA_OFFER_FINISH_SINCE_VERSION) {
		wl_data_offer_finish(disp->dnd_offer);
	}
	if (disp->dnd_offer != disp->selection_offer) {
		wl_data_offer_destroy(disp->dnd_offer);
	}
	disp->dnd_offer = NULL;
	disp->dnd_target = NULL;
	wl_display_flush(disp->display);
}

static void data_device_handle_selection(void *data, struct wl_data_device *dev, struct wl_data_offer *offer) {
	(void)dev;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->selection_offer && disp->selection_offer != offer) {
		wl_data_offer_destroy(disp->selection_offer);
	}
	disp->selection_offer = offer;
	if (offer && offer == disp->pending_offer) {
		disp->selection_offer_has_utf8 = disp->pending_offer_has_utf8;
		disp->selection_offer_has_text = disp->pending_offer_has_text;
		disp->pending_offer = NULL;
	} else {
		disp->selection_offer_has_utf8 = false;
		disp->selection_offer_has_text = false;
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
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (fd >= 0) {
		if (disp->clip_data && disp->clip_len > 0) {
			ssize_t off = 0;
			while (off < disp->clip_len) {
				ssize_t n = write(fd, disp->clip_data + off, (size_t)(disp->clip_len - off));
				if (n <= 0) break;
				off += n;
			}
		}
		close(fd);
	}
}
static void data_source_handle_cancelled(void *data, struct wl_data_source *src) {
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->data_source == src) {
		disp->data_source = NULL;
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

/* --- zwp_primary_selection_v1 --- */
static void primary_offer_handle_offer(void *data, struct zwp_primary_selection_offer_v1 *offer, const char *mime) {
	(void)offer;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (!mime) return;
	if (strcmp(mime, "text/plain;charset=utf-8") == 0) {
		disp->pending_primary_has_utf8 = true;
	} else if (strcmp(mime, "text/plain") == 0) {
		disp->pending_primary_has_text = true;
	}
}

static const struct zwp_primary_selection_offer_v1_listener witty_primary_offer_listener = {
	.offer = primary_offer_handle_offer,
};

static void primary_dev_handle_data_offer(void *data, struct zwp_primary_selection_device_v1 *dev, struct zwp_primary_selection_offer_v1 *offer) {
	(void)dev;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->pending_primary_offer && disp->pending_primary_offer != disp->primary_offer) {
		zwp_primary_selection_offer_v1_destroy(disp->pending_primary_offer);
	}
	disp->pending_primary_offer = offer;
	disp->pending_primary_has_utf8 = false;
	disp->pending_primary_has_text = false;
	if (offer) {
		zwp_primary_selection_offer_v1_add_listener(offer, &witty_primary_offer_listener, disp);
	}
}

static void primary_dev_handle_selection(void *data, struct zwp_primary_selection_device_v1 *dev, struct zwp_primary_selection_offer_v1 *offer) {
	(void)dev;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->primary_offer && disp->primary_offer != offer) {
		zwp_primary_selection_offer_v1_destroy(disp->primary_offer);
	}
	disp->primary_offer = offer;
	if (offer && offer == disp->pending_primary_offer) {
		disp->primary_has_utf8 = disp->pending_primary_has_utf8;
		disp->primary_has_text = disp->pending_primary_has_text;
		disp->pending_primary_offer = NULL;
	} else {
		disp->primary_has_utf8 = false;
		disp->primary_has_text = false;
	}
}

static const struct zwp_primary_selection_device_v1_listener witty_primary_dev_listener = {
	.data_offer = primary_dev_handle_data_offer,
	.selection = primary_dev_handle_selection,
};

static void primary_source_handle_send(void *data, struct zwp_primary_selection_source_v1 *src, const char *mime, int32_t fd) {
	(void)src; (void)mime;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (fd >= 0) {
		if (disp->primary_data && disp->primary_len > 0) {
			ssize_t off = 0;
			while (off < disp->primary_len) {
				ssize_t n = write(fd, disp->primary_data + off, (size_t)(disp->primary_len - off));
				if (n <= 0) break;
				off += n;
			}
		}
		close(fd);
	}
}

static void primary_source_handle_cancelled(void *data, struct zwp_primary_selection_source_v1 *src) {
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (disp->primary_source == src) {
		disp->primary_source = NULL;
	}
	zwp_primary_selection_source_v1_destroy(src);
}

static const struct zwp_primary_selection_source_v1_listener witty_primary_source_listener = {
	.send = primary_source_handle_send,
	.cancelled = primary_source_handle_cancelled,
};

/* --- xdg_activation_v1 --- */
static void activation_token_handle_done(void *data, struct xdg_activation_token_v1 *tok, const char *token) {
	(void)tok;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	free(disp->activation_token_result);
	disp->activation_token_result = (token && token[0]) ? strdup(token) : NULL;
	disp->activation_token_done = true;
}

static const struct xdg_activation_token_v1_listener witty_activation_token_listener = {
	.done = activation_token_handle_done,
};

/* --- ext_background_effect_v1 --- */
static void bg_effect_mgr_handle_capabilities(void *data, struct ext_background_effect_manager_v1 *mgr, uint32_t flags) {
	(void)mgr;
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	disp->bg_effect_blur_cap = (flags & EXT_BACKGROUND_EFFECT_MANAGER_V1_CAPABILITY_BLUR) != 0;
}

static const struct ext_background_effect_manager_v1_listener witty_bg_effect_mgr_listener = {
	.capabilities = bg_effect_mgr_handle_capabilities,
};

/* --- wp_presentation --- */
static void presentation_handle_clock_id(void *data, struct wp_presentation *p, uint32_t clk_id) {
	(void)p;
	((WittyWlDisplay *)data)->pres_clock_id = clk_id;
}

static const struct wp_presentation_listener witty_presentation_listener = {
	.clock_id = presentation_handle_clock_id,
};

static void pres_feedback_handle_sync_output(void *data, struct wp_presentation_feedback *fb, struct wl_output *out) {
	(void)data; (void)fb; (void)out;
}

static void pres_feedback_handle_presented(void *data, struct wp_presentation_feedback *fb, uint32_t tv_sec_hi, uint32_t tv_sec_lo, uint32_t tv_nsec, uint32_t refresh, uint32_t seq_hi, uint32_t seq_lo, uint32_t flags) {
	(void)seq_hi; (void)seq_lo;
	WittyWlWindow *win = (WittyWlWindow *)data;
	uint64_t sec = ((uint64_t)tv_sec_hi << 32) | (uint64_t)tv_sec_lo;
	win->last_pres_ns = sec * 1000000000ULL + (uint64_t)tv_nsec;
	win->last_pres_refresh_ns = refresh;
	win->last_pres_flags = flags;
	if (win->pres_feedback == fb) {
		win->pres_feedback = NULL;
	}
	wp_presentation_feedback_destroy(fb);
}

static void pres_feedback_handle_discarded(void *data, struct wp_presentation_feedback *fb) {
	WittyWlWindow *win = (WittyWlWindow *)data;
	if (win->pres_feedback == fb) {
		win->pres_feedback = NULL;
	}
	wp_presentation_feedback_destroy(fb);
}

static const struct wp_presentation_feedback_listener witty_pres_feedback_listener = {
	.sync_output = pres_feedback_handle_sync_output,
	.presented = pres_feedback_handle_presented,
	.discarded = pres_feedback_handle_discarded,
};

/* --- wp_color_management_v1 --- */
static void color_mgr_handle_intent(void *data, struct wp_color_manager_v1 *m, uint32_t intent) { (void)data; (void)m; (void)intent; }
static void color_mgr_handle_feature(void *data, struct wp_color_manager_v1 *m, uint32_t feature) {
	(void)m;
	if (feature < 32) ((WittyWlDisplay *)data)->color_mgr_features |= (1u << feature);
}
static void color_mgr_handle_tf_named(void *data, struct wp_color_manager_v1 *m, uint32_t tf) { (void)data; (void)m; (void)tf; }
static void color_mgr_handle_primaries_named(void *data, struct wp_color_manager_v1 *m, uint32_t prim) { (void)data; (void)m; (void)prim; }
static void color_mgr_handle_done(void *data, struct wp_color_manager_v1 *m) {
	(void)m;
	((WittyWlDisplay *)data)->color_mgr_ready = true;
}

static const struct wp_color_manager_v1_listener witty_color_mgr_listener = {
	.supported_intent = color_mgr_handle_intent,
	.supported_feature = color_mgr_handle_feature,
	.supported_tf_named = color_mgr_handle_tf_named,
	.supported_primaries_named = color_mgr_handle_primaries_named,
	.done = color_mgr_handle_done,
};

/* --- wl_seat --- */
static void wl_seat_handle_capabilities(void *data, struct wl_seat *seat, uint32_t caps) {
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if ((caps & WL_SEAT_CAPABILITY_KEYBOARD) && !disp->keyboard) {
		disp->keyboard = wl_seat_get_keyboard(seat);
		if (disp->keyboard) {
			wl_keyboard_add_listener(disp->keyboard, &witty_wl_keyboard_listener, disp);
		}
	} else if (!(caps & WL_SEAT_CAPABILITY_KEYBOARD) && disp->keyboard) {
		witty_stop_repeat(disp);
		wl_keyboard_destroy(disp->keyboard);
		disp->keyboard = NULL;
	}

	if ((caps & WL_SEAT_CAPABILITY_POINTER) && !disp->pointer) {
		disp->pointer = wl_seat_get_pointer(seat);
		if (disp->pointer) {
			wl_pointer_add_listener(disp->pointer, &witty_wl_pointer_listener, disp);
			if (disp->cursor_shape_mgr && !disp->cursor_shape_dev) {
				disp->cursor_shape_dev = wp_cursor_shape_manager_v1_get_pointer(disp->cursor_shape_mgr, disp->pointer);
			}
		}
	} else if (!(caps & WL_SEAT_CAPABILITY_POINTER) && disp->pointer) {
		if (disp->cursor_shape_dev) {
			wp_cursor_shape_device_v1_destroy(disp->cursor_shape_dev);
			disp->cursor_shape_dev = NULL;
		}
		wl_pointer_destroy(disp->pointer);
		disp->pointer = NULL;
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

static bool witty_track_output(WittyWlDisplay *disp, struct wl_output *output, uint32_t name, uint32_t version) {
	if (!disp || !output) {
		return false;
	}
	if (disp->output_count == disp->output_cap) {
		size_t new_cap = disp->output_cap > 0 ? disp->output_cap * 2 : 4;
		WittyWlOutputEntry *next = (WittyWlOutputEntry *)realloc(disp->outputs, new_cap * sizeof(WittyWlOutputEntry));
		if (!next) {
			return false;
		}
		disp->outputs = next;
		disp->output_cap = new_cap;
	}
	disp->outputs[disp->output_count++] = (WittyWlOutputEntry){
		.output = output,
		.name = name,
		.version = version,
	};
	return true;
}

static void witty_remove_output(WittyWlDisplay *disp, uint32_t name) {
	if (!disp || !disp->outputs) {
		return;
	}
	for (size_t i = 0; i < disp->output_count; ++i) {
		if (disp->outputs[i].name == name) {
			witty_destroy_output_entry(&disp->outputs[i]);
			if (i + 1 < disp->output_count) {
				memmove(&disp->outputs[i], &disp->outputs[i + 1], (disp->output_count - (i + 1)) * sizeof(WittyWlOutputEntry));
			}
			--disp->output_count;
			return;
		}
	}
}

static void wl_registry_handle_global(void *data, struct wl_registry *reg, uint32_t name, const char *iface, uint32_t version) {
	WittyWlDisplay *disp = (WittyWlDisplay *)data;
	if (strcmp(iface, wl_compositor_interface.name) == 0) {
		uint32_t v = version < 6 ? version : 6;
		disp->compositor = (struct wl_compositor *)wl_registry_bind(reg, name, &wl_compositor_interface, v);
	} else if (strcmp(iface, wl_shm_interface.name) == 0) {
		disp->shm = (struct wl_shm *)wl_registry_bind(reg, name, &wl_shm_interface, 1);
	} else if (strcmp(iface, xdg_wm_base_interface.name) == 0) {
		uint32_t v = version < 5 ? version : 5;
		disp->xdg_wm_base = (struct xdg_wm_base *)wl_registry_bind(reg, name, &xdg_wm_base_interface, v);
		xdg_wm_base_add_listener(disp->xdg_wm_base, &witty_xdg_wm_base_listener, disp);
	} else if (strcmp(iface, wl_seat_interface.name) == 0) {
		uint32_t v = version < 7 ? version : 7;
		disp->seat = (struct wl_seat *)wl_registry_bind(reg, name, &wl_seat_interface, v);
		wl_seat_add_listener(disp->seat, &witty_wl_seat_listener, disp);
	} else if (strcmp(iface, wl_output_interface.name) == 0) {
		uint32_t v = version < 4 ? version : 4;
		struct wl_output *out = (struct wl_output *)wl_registry_bind(reg, name, &wl_output_interface, v);
		if (out) {
			wl_output_add_listener(out, &witty_wl_output_listener, disp);
			if (!witty_track_output(disp, out, name, v)) {
				WittyWlOutputEntry tmp = { .output = out, .name = name, .version = v };
				witty_destroy_output_entry(&tmp);
			}
		}
	} else if (strcmp(iface, zxdg_decoration_manager_v1_interface.name) == 0) {
		disp->decoration_mgr = (struct zxdg_decoration_manager_v1 *)wl_registry_bind(reg, name, &zxdg_decoration_manager_v1_interface, 1);
	} else if (strcmp(iface, wp_viewporter_interface.name) == 0) {
		disp->viewporter = (struct wp_viewporter *)wl_registry_bind(reg, name, &wp_viewporter_interface, 1);
	} else if (strcmp(iface, wp_fractional_scale_manager_v1_interface.name) == 0) {
		disp->fractional_scale_mgr = (struct wp_fractional_scale_manager_v1 *)wl_registry_bind(reg, name, &wp_fractional_scale_manager_v1_interface, 1);
	} else if (strcmp(iface, wp_cursor_shape_manager_v1_interface.name) == 0) {
		disp->cursor_shape_mgr = (struct wp_cursor_shape_manager_v1 *)wl_registry_bind(reg, name, &wp_cursor_shape_manager_v1_interface, 1);
	} else if (strcmp(iface, zwp_text_input_manager_v3_interface.name) == 0) {
		disp->text_input_mgr = (struct zwp_text_input_manager_v3 *)wl_registry_bind(reg, name, &zwp_text_input_manager_v3_interface, 1);
	} else if (strcmp(iface, wl_data_device_manager_interface.name) == 0) {
		uint32_t v = version < 3 ? version : 3;
		disp->data_device_mgr = (struct wl_data_device_manager *)wl_registry_bind(reg, name, &wl_data_device_manager_interface, v);
	} else if (strcmp(iface, zwp_primary_selection_device_manager_v1_interface.name) == 0) {
		disp->primary_sel_mgr = (struct zwp_primary_selection_device_manager_v1 *)wl_registry_bind(reg, name, &zwp_primary_selection_device_manager_v1_interface, 1);
	} else if (strcmp(iface, xdg_activation_v1_interface.name) == 0) {
		disp->xdg_activation = (struct xdg_activation_v1 *)wl_registry_bind(reg, name, &xdg_activation_v1_interface, 1);
	} else if (strcmp(iface, ext_background_effect_manager_v1_interface.name) == 0) {
		disp->bg_effect_mgr = (struct ext_background_effect_manager_v1 *)wl_registry_bind(reg, name, &ext_background_effect_manager_v1_interface, 1);
		ext_background_effect_manager_v1_add_listener(disp->bg_effect_mgr, &witty_bg_effect_mgr_listener, disp);
	} else if (strcmp(iface, wp_tearing_control_manager_v1_interface.name) == 0) {
		disp->tearing_mgr = (struct wp_tearing_control_manager_v1 *)wl_registry_bind(reg, name, &wp_tearing_control_manager_v1_interface, 1);
	} else if (strcmp(iface, wp_presentation_interface.name) == 0) {
		disp->presentation = (struct wp_presentation *)wl_registry_bind(reg, name, &wp_presentation_interface, 1);
		wp_presentation_add_listener(disp->presentation, &witty_presentation_listener, disp);
	} else if (strcmp(iface, wp_color_manager_v1_interface.name) == 0) {
		disp->color_mgr = (struct wp_color_manager_v1 *)wl_registry_bind(reg, name, &wp_color_manager_v1_interface, 1);
		wp_color_manager_v1_add_listener(disp->color_mgr, &witty_color_mgr_listener, disp);
	} else if (strcmp(iface, zwlr_layer_shell_v1_interface.name) == 0) {
		/* Earlier versions cannot release exclusive keyboard focus on demand. */
		if (!witty_wl_layer_version_supported(version)) return;
		disp->layer_shell = (struct zwlr_layer_shell_v1 *)wl_registry_bind(reg, name, &zwlr_layer_shell_v1_interface, 4);
	}
}

static void wl_registry_handle_global_remove(void *data, struct wl_registry *reg, uint32_t name) {
	(void)reg;
	witty_remove_output((WittyWlDisplay *)data, name);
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

void *witty_wl_display_init(char *err_buf, int err_buf_len) {
	WittyWlDisplay *disp = (WittyWlDisplay *)calloc(1, sizeof(WittyWlDisplay));
	if (!disp) {
		set_err(err_buf, err_buf_len, "out of memory allocating Wayland display");
		return NULL;
	}
	disp->repeat_timer_fd = timerfd_create(CLOCK_MONOTONIC, TFD_NONBLOCK | TFD_CLOEXEC);
	disp->wakeup_efd = eventfd(0, EFD_NONBLOCK | EFD_CLOEXEC);
	disp->ipc_fd = -1;
	disp->int_scale = 1;
	disp->refresh_mhz = 60000;
	disp->repeat_rate = 25;
	disp->repeat_delay = 500;

	disp->display = wl_display_connect(NULL);
	if (!disp->display) {
		set_err(err_buf, err_buf_len, "wl_display_connect failed (no active Wayland compositor)");
		witty_wl_display_deinit(disp);
		return NULL;
	}

	disp->registry = wl_display_get_registry(disp->display);
	wl_registry_add_listener(disp->registry, &witty_wl_registry_listener, disp);
	wl_display_roundtrip(disp->display);

	if (!disp->compositor || !disp->shm || !disp->xdg_wm_base) {
		set_err(err_buf, err_buf_len, "Wayland compositor missing wl_compositor, wl_shm, or xdg_wm_base");
		witty_wl_display_deinit(disp);
		return NULL;
	}

	if (disp->seat) {
		if (disp->data_device_mgr) {
			disp->data_device = wl_data_device_manager_get_data_device(disp->data_device_mgr, disp->seat);
			if (disp->data_device) {
				wl_data_device_add_listener(disp->data_device, &witty_data_device_listener, disp);
			}
		}
		if (disp->primary_sel_mgr) {
			disp->primary_dev = zwp_primary_selection_device_manager_v1_get_device(disp->primary_sel_mgr, disp->seat);
			if (disp->primary_dev) {
				zwp_primary_selection_device_v1_add_listener(disp->primary_dev, &witty_primary_dev_listener, disp);
			}
		}
		if (disp->text_input_mgr) {
			disp->text_input = zwp_text_input_manager_v3_get_text_input(disp->text_input_mgr, disp->seat);
			if (disp->text_input) {
				zwp_text_input_v3_add_listener(disp->text_input, &witty_text_input_listener, disp);
			}
		}
	}

	wl_display_roundtrip(disp->display);
	return disp;
}

void witty_wl_display_deinit(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	if (!disp) return;
	witty_stop_repeat(disp);
	while (disp->window_count > 0) {
		WittyWlWindow *win = disp->windows[disp->window_count - 1];
		win->owns_display = false;
		witty_wl_window_destroy(win);
	}
	free(disp->windows);
	disp->windows = NULL;
	disp->window_count = 0;
	disp->window_cap = 0;

	if (disp->data_source) wl_data_source_destroy(disp->data_source);
	if (disp->selection_offer) wl_data_offer_destroy(disp->selection_offer);
	if (disp->pending_offer && disp->pending_offer != disp->selection_offer) wl_data_offer_destroy(disp->pending_offer);
	if (disp->dnd_offer && disp->dnd_offer != disp->selection_offer) wl_data_offer_destroy(disp->dnd_offer);
	if (disp->data_device) wl_data_device_destroy(disp->data_device);
	if (disp->primary_source) zwp_primary_selection_source_v1_destroy(disp->primary_source);
	if (disp->primary_offer) zwp_primary_selection_offer_v1_destroy(disp->primary_offer);
	if (disp->pending_primary_offer && disp->pending_primary_offer != disp->primary_offer) zwp_primary_selection_offer_v1_destroy(disp->pending_primary_offer);
	if (disp->primary_dev) zwp_primary_selection_device_v1_destroy(disp->primary_dev);
	if (disp->text_input) zwp_text_input_v3_destroy(disp->text_input);
	if (disp->cursor_shape_dev) wp_cursor_shape_device_v1_destroy(disp->cursor_shape_dev);
	if (disp->pointer) wl_pointer_destroy(disp->pointer);
	if (disp->keyboard) wl_keyboard_destroy(disp->keyboard);
	if (disp->cursor_shape_mgr) wp_cursor_shape_manager_v1_destroy(disp->cursor_shape_mgr);
	if (disp->fractional_scale_mgr) wp_fractional_scale_manager_v1_destroy(disp->fractional_scale_mgr);
	if (disp->viewporter) wp_viewporter_destroy(disp->viewporter);
	if (disp->decoration_mgr) zxdg_decoration_manager_v1_destroy(disp->decoration_mgr);
	if (disp->text_input_mgr) zwp_text_input_manager_v3_destroy(disp->text_input_mgr);
	if (disp->color_mgr) wp_color_manager_v1_destroy(disp->color_mgr);
	if (disp->presentation) wp_presentation_destroy(disp->presentation);
	if (disp->tearing_mgr) wp_tearing_control_manager_v1_destroy(disp->tearing_mgr);
	if (disp->bg_effect_mgr) ext_background_effect_manager_v1_destroy(disp->bg_effect_mgr);
	if (disp->xdg_activation) xdg_activation_v1_destroy(disp->xdg_activation);
	if (disp->primary_sel_mgr) zwp_primary_selection_device_manager_v1_destroy(disp->primary_sel_mgr);
	if (disp->data_device_mgr) wl_data_device_manager_destroy(disp->data_device_mgr);
	if (disp->layer_shell) {
		if (zwlr_layer_shell_v1_get_version(disp->layer_shell) >= ZWLR_LAYER_SHELL_V1_DESTROY_SINCE_VERSION) {
			zwlr_layer_shell_v1_destroy(disp->layer_shell);
		} else {
			wl_proxy_destroy((struct wl_proxy *)disp->layer_shell);
		}
	}
	for (size_t i = 0; i < disp->output_count; ++i) {
		witty_destroy_output_entry(&disp->outputs[i]);
	}
	free(disp->outputs);
	disp->outputs = NULL;
	disp->output_count = 0;
	disp->output_cap = 0;
	if (disp->seat) wl_seat_destroy(disp->seat);
	if (disp->xdg_wm_base) xdg_wm_base_destroy(disp->xdg_wm_base);
	if (disp->shm) wl_shm_destroy(disp->shm);
	if (disp->compositor) wl_compositor_destroy(disp->compositor);
	if (disp->registry) wl_registry_destroy(disp->registry);
	if (disp->display) wl_display_disconnect(disp->display);

	if (disp->xkb_state && g_xkb.ready) g_xkb.state_unref(disp->xkb_state);
	if (disp->xkb_keymap && g_xkb.ready) g_xkb.keymap_unref(disp->xkb_keymap);
	if (disp->xkb_ctx && g_xkb.ready) g_xkb.context_unref(disp->xkb_ctx);

	if (disp->repeat_timer_fd >= 0) close(disp->repeat_timer_fd);
	if (disp->wakeup_efd >= 0) close(disp->wakeup_efd);
	free(disp->clip_data);
	free(disp->primary_data);
	free(disp->activation_token_result);
	free(disp);
}

void witty_wl_display_set_ipc_fd(void *disp_ptr, int ipc_fd) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	if (disp) {
		disp->ipc_fd = ipc_fd;
	}
}

void witty_wl_display_wakeup(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	if (!disp || disp->wakeup_efd < 0) return;
	uint64_t one = 1;
	ssize_t unused = write(disp->wakeup_efd, &one, sizeof(one));
	(void)unused;
}

uint32_t witty_wl_display_window_count(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	return disp ? (uint32_t)disp->window_count : 0;
}

int32_t witty_wl_display_int_scale(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	return (disp && disp->int_scale > 0) ? disp->int_scale : 1;
}

int32_t witty_wl_display_refresh_mhz(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	return (disp && disp->refresh_mhz > 0) ? disp->refresh_mhz : 60000;
}

static void witty_layer_configure(void *data, struct zwlr_layer_surface_v1 *surf, uint32_t serial, uint32_t width, uint32_t height) {
	WittyWlWindow *win = data;
	if (win->closed) return;
	zwlr_layer_surface_v1_ack_configure(surf, serial);
	if (width) win->logical_w = (int32_t)width;
	if (height) win->logical_h = (int32_t)height;
	win->configured = true;
	if (win->cbs.on_configure) {
		win->cbs.on_configure(win->cbs.user_data, win->logical_w, win->logical_h, win->activated, false, false);
	}
}

static void witty_layer_closed(void *data, struct zwlr_layer_surface_v1 *surf) {
	(void)surf;
	WittyWlWindow *win = data;
	win->closed = true;
	win->configured = false;
	if (win->cbs.on_close) win->cbs.on_close(win->cbs.user_data);
}

static const struct zwlr_layer_surface_v1_listener witty_layer_listener = {
	.configure = witty_layer_configure,
	.closed = witty_layer_closed,
};

bool witty_wl_layer_version_supported(uint32_t version) {
	return version >= ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_ON_DEMAND_SINCE_VERSION;
}

bool witty_wl_display_has_layer_shell(void *disp_ptr) {
	WittyWlDisplay *disp = disp_ptr;
	return disp && disp->layer_shell;
}

bool witty_wl_layer_refocus(void *win_ptr) {
	WittyWlWindow *win = win_ptr;
	if (!win || !win->layer_surf || win->closed || !win->layer_has_focused ||
			win->activated || !win->disp->keyboard) return false;
	/* A subsequent keyboard enter restores normal on-demand behavior. */
	win->layer_has_focused = false;
	zwlr_layer_surface_v1_set_keyboard_interactivity(win->layer_surf,
		ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE);
	wl_surface_commit(win->surface);
	return true;
}

void witty_wl_layer_set_geometry(void *win_ptr, uint32_t anchor, int32_t width, int32_t height) {
	WittyWlWindow *win = win_ptr;
	if (!win || !win->layer_surf || width <= 0 || height <= 0) return;
	win->logical_w = width;
	win->logical_h = height;
	zwlr_layer_surface_v1_set_anchor(win->layer_surf, anchor);
	zwlr_layer_surface_v1_set_size(win->layer_surf, width, height);
}

static void *witty_create_window(void *disp_ptr, const char *app_id, const char *title, int32_t width, int32_t height, bool fullscreen, bool decorated, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len, bool layer, uint32_t keyboard_mode) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	if (!disp || !disp->compositor || !disp->xdg_wm_base) {
		set_err(err_buf, err_buf_len, "Wayland display not initialized");
		return NULL;
	}
	WittyWlWindow *win = (WittyWlWindow *)calloc(1, sizeof(WittyWlWindow));
	if (!win) {
		set_err(err_buf, err_buf_len, "out of memory allocating Wayland window");
		return NULL;
	}
	win->disp = disp;
	win->shm_fd = -1;
	win->sparse_pool.fd = -1;
	win->front_slot = -1;
	win->logical_w = width > 0 ? width : 800;
	win->logical_h = height > 0 ? height : 600;
	win->frac_scale = (double)(disp->int_scale > 0 ? disp->int_scale : 1);
	win->cursor_visible = true;
	win->last_cursor_shape = WITTY_WL_CURSOR_TEXT;
	if (cbs) win->cbs = *cbs;

	win->surface = wl_compositor_create_surface(disp->compositor);
	if (!win->surface) {
		set_err(err_buf, err_buf_len, "wl_compositor_create_surface failed");
		free(win);
		return NULL;
	}

	if (layer) {
		win->layer_surf = zwlr_layer_shell_v1_get_layer_surface(disp->layer_shell, win->surface,
			NULL, ZWLR_LAYER_SHELL_V1_LAYER_OVERLAY, "witty-quick-terminal");
		if (!win->layer_surf) {
			set_err(err_buf, err_buf_len, "failed to create Quick Terminal layer");
			witty_wl_window_destroy(win);
			return NULL;
		}
		zwlr_layer_surface_v1_add_listener(win->layer_surf, &witty_layer_listener, win);
		/* Ask for the output's usable logical size before the first buffer.
		 * The configure callback sets the requested edge and dimensions. */
		zwlr_layer_surface_v1_set_anchor(win->layer_surf, ZWLR_LAYER_SURFACE_V1_ANCHOR_TOP |
			ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM | ZWLR_LAYER_SURFACE_V1_ANCHOR_LEFT |
			ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT);
		zwlr_layer_surface_v1_set_size(win->layer_surf, 0, 0);
		win->layer_on_demand = keyboard_mode == ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_ON_DEMAND;
		zwlr_layer_surface_v1_set_keyboard_interactivity(win->layer_surf, win->layer_on_demand
			? ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_EXCLUSIVE : keyboard_mode);
	} else {
		win->xdg_surface = xdg_wm_base_get_xdg_surface(disp->xdg_wm_base, win->surface);
		xdg_surface_add_listener(win->xdg_surface, &witty_xdg_surface_listener, win);
		win->xdg_toplevel = xdg_surface_get_toplevel(win->xdg_surface);
		xdg_toplevel_add_listener(win->xdg_toplevel, &witty_xdg_toplevel_listener, win);

		if (app_id && app_id[0]) {
			xdg_toplevel_set_app_id(win->xdg_toplevel, app_id);
		}
		xdg_toplevel_set_title(win->xdg_toplevel, (title && title[0]) ? title : "Witty");

		if (disp->decoration_mgr) {
			win->decoration = zxdg_decoration_manager_v1_get_toplevel_decoration(disp->decoration_mgr, win->xdg_toplevel);
			if (win->decoration) {
				zxdg_toplevel_decoration_v1_set_mode(win->decoration,
					decorated ? ZXDG_TOPLEVEL_DECORATION_V1_MODE_SERVER_SIDE : ZXDG_TOPLEVEL_DECORATION_V1_MODE_CLIENT_SIDE);
			}
		}
	}

	if (disp->fractional_scale_mgr) {
		win->fractional_scale = wp_fractional_scale_manager_v1_get_fractional_scale(disp->fractional_scale_mgr, win->surface);
		if (win->fractional_scale) {
			wp_fractional_scale_v1_add_listener(win->fractional_scale, &witty_fractional_scale_listener, win);
		}
	}
	if (disp->viewporter) {
		win->viewport = wp_viewporter_get_viewport(disp->viewporter, win->surface);
	}

	if (fullscreen) {
		xdg_toplevel_set_fullscreen(win->xdg_toplevel, NULL);
	}

	if (!witty_wl_register_window(disp, win)) {
		set_err(err_buf, err_buf_len, "out of memory registering Wayland window");
		witty_wl_window_destroy(win);
		return NULL;
	}

	witty_wl_set_opaque(win, opaque);
	wl_surface_commit(win->surface);
	/* Layer configuration is asynchronous. Its owner must be installed
	 * before the first callback, and no buffer may precede configure. */
	if (!layer) wl_display_roundtrip(disp->display);
	return win;
}

void *witty_wl_window_create(void *disp_ptr, const char *app_id, const char *title, int32_t width, int32_t height, bool fullscreen, bool decorated, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len) {
	return witty_create_window(disp_ptr, app_id, title, width, height, fullscreen, decorated, opaque,
		cbs, err_buf, err_buf_len, false, 0);
}

void *witty_wl_layer_create(void *disp_ptr, uint32_t keyboard_mode, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len) {
	WittyWlDisplay *disp = disp_ptr;
	if (!witty_wl_display_has_layer_shell(disp)) {
		set_err(err_buf, err_buf_len, "quick terminal requires layer-shell v4");
		return NULL;
	}
	return witty_create_window(disp, NULL, NULL, 800, 600, false, false, opaque,
		cbs, err_buf, err_buf_len, true, keyboard_mode);
}

void witty_wl_window_destroy(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win) return;
	WittyWlDisplay *disp = win->disp;
	bool owns_display = win->owns_display;

	if (disp) {
		if (disp->kbd_focus == win) {
			witty_stop_repeat(disp);
			disp->kbd_focus = NULL;
		}
		if (disp->ptr_focus == win) {
			disp->ptr_focus = NULL;
		}
		if (disp->ime_focus == win) {
			disp->ime_focus = NULL;
		}
		if (disp->dnd_target == win) {
			disp->dnd_target = NULL;
		}
		witty_wl_unregister_window(disp, win);
	}

	witty_destroy_shm(win);
	if (win->frame_cb) {
		wl_callback_destroy(win->frame_cb);
		win->frame_cb = NULL;
	}
	if (win->pres_feedback) {
		wp_presentation_feedback_destroy(win->pres_feedback);
		win->pres_feedback = NULL;
	}
	if (win->tearing_ctrl) wp_tearing_control_v1_destroy(win->tearing_ctrl);
	if (win->bg_effect_surface) ext_background_effect_surface_v1_destroy(win->bg_effect_surface);
	if (win->layer_focus_sync) wl_callback_destroy(win->layer_focus_sync);
	if (win->layer_surf) zwlr_layer_surface_v1_destroy(win->layer_surf);
	if (win->fractional_scale) wp_fractional_scale_v1_destroy(win->fractional_scale);
	if (win->viewport) wp_viewport_destroy(win->viewport);
	if (win->decoration) zxdg_toplevel_decoration_v1_destroy(win->decoration);
	if (win->xdg_toplevel) xdg_toplevel_destroy(win->xdg_toplevel);
	if (win->xdg_surface) xdg_surface_destroy(win->xdg_surface);
	if (win->surface) wl_surface_destroy(win->surface);
	if (disp && disp->display) {
		wl_display_flush(disp->display);
	}

	free(win->ime_pending_preedit);
	free(win->ime_pending_commit);
	free(win);

	if (owns_display && disp) {
		witty_wl_display_deinit(disp);
	}
}

void *witty_wl_window_display(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win ? win->disp : NULL;
}

void *witty_wl_init(const char *app_id, const char *title, int32_t width, int32_t height, bool fullscreen, bool decorated, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len) {
	void *disp = witty_wl_display_init(err_buf, err_buf_len);
	if (!disp) return NULL;
	WittyWlWindow *win = (WittyWlWindow *)witty_wl_window_create(disp, app_id, title, width, height, fullscreen, decorated, opaque, cbs, err_buf, err_buf_len);
	if (!win) {
		witty_wl_display_deinit(disp);
		return NULL;
	}
	win->owns_display = true;
	return win;
}

void witty_wl_deinit(void *win_ptr) {
	witty_wl_window_destroy(win_ptr);
}

void witty_wl_set_title(void *win_ptr, const char *title) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->xdg_toplevel || !win->disp) return;
	xdg_toplevel_set_title(win->xdg_toplevel, (title && title[0]) ? title : "Witty");
	if (win->disp->display) wl_display_flush(win->disp->display);
}

void witty_wl_set_fullscreen(void *win_ptr, bool fullscreen) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->xdg_toplevel || !win->disp) return;
	if (fullscreen) {
		xdg_toplevel_set_fullscreen(win->xdg_toplevel, NULL);
	} else {
		xdg_toplevel_unset_fullscreen(win->xdg_toplevel);
	}
	if (win->disp->display) wl_display_flush(win->disp->display);
}

void witty_wl_set_maximized(void *win_ptr, bool maximized) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->xdg_toplevel || !win->disp) return;
	if (maximized) {
		xdg_toplevel_set_maximized(win->xdg_toplevel);
	} else {
		xdg_toplevel_unset_maximized(win->xdg_toplevel);
	}
	if (win->disp->display) wl_display_flush(win->disp->display);
}

static volatile sig_atomic_t g_witty_wl_sigusr2_pending = 0;
static volatile sig_atomic_t g_witty_wl_sigusr2_efd = -1;

static void witty_wl_sigusr2_handler(int sig) {
	(void)sig;
	int saved_errno = errno;
	g_witty_wl_sigusr2_pending = 1;
	int efd = (int)g_witty_wl_sigusr2_efd;
	if (efd >= 0) {
		uint64_t one = 1;
		ssize_t unused = write(efd, &one, sizeof(one));
		(void)unused;
	}
	errno = saved_errno;
}

bool witty_wl_display_sigusr2_install(void *disp_ptr) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	g_witty_wl_sigusr2_pending = 0;
	g_witty_wl_sigusr2_efd = (disp && disp->wakeup_efd >= 0) ? (sig_atomic_t)disp->wakeup_efd : -1;
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = witty_wl_sigusr2_handler;
	sigemptyset(&sa.sa_mask);
	sa.sa_flags = SA_RESTART;
	return sigaction(SIGUSR2, &sa, NULL) == 0;
}

bool witty_wl_sigusr2_install(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return witty_wl_display_sigusr2_install(win ? win->disp : NULL);
}

void witty_wl_sigusr2_uninstall(void) {
	struct sigaction sa;
	memset(&sa, 0, sizeof(sa));
	sa.sa_handler = SIG_DFL;
	sigemptyset(&sa.sa_mask);
	(void)sigaction(SIGUSR2, &sa, NULL);
	g_witty_wl_sigusr2_efd = -1;
	g_witty_wl_sigusr2_pending = 0;
}

bool witty_wl_sigusr2_take_pending(void) {
	if (g_witty_wl_sigusr2_pending != 0) {
		g_witty_wl_sigusr2_pending = 0;
		return true;
	}
	return false;
}

bool witty_wl_opaque_region_dims(bool opaque, int32_t width, int32_t height, int32_t *out_w, int32_t *out_h) {
	if (!opaque) {
		if (out_w) *out_w = 0;
		if (out_h) *out_h = 0;
		return false;
	}
	int32_t w = width > 0 ? width : INT32_MAX;
	int32_t h = height > 0 ? height : INT32_MAX;
	if (out_w) *out_w = w;
	if (out_h) *out_h = h;
	return true;
}

static bool witty_wl_sync_opaque_internal(WittyWlWindow *win, bool opaque) {
	if (!win || !win->surface || !win->disp || !win->disp->compositor) return false;
	win->opaque_wanted = opaque;
	int32_t target_w = 0;
	int32_t target_h = 0;
	bool want_region = witty_wl_opaque_region_dims(opaque, win->logical_w, win->logical_h, &target_w, &target_h);
	if (want_region) {
		if (win->opaque_region_set && win->opaque_region_w == target_w && win->opaque_region_h == target_h) {
			return false;
		}
		struct wl_region *reg = wl_compositor_create_region(win->disp->compositor);
		if (reg) {
			wl_region_add(reg, 0, 0, target_w, target_h);
			wl_surface_set_opaque_region(win->surface, reg);
			wl_region_destroy(reg);
			win->opaque_region_set = true;
			win->opaque_region_w = target_w;
			win->opaque_region_h = target_h;
			return true;
		}
		return false;
	}
	if (win->opaque_region_set) {
		wl_surface_set_opaque_region(win->surface, NULL);
		win->opaque_region_set = false;
		win->opaque_region_w = 0;
		win->opaque_region_h = 0;
		return true;
	}
	return false;
}

void witty_wl_set_opaque(void *win_ptr, bool opaque) {
	(void)witty_wl_sync_opaque_internal((WittyWlWindow *)win_ptr, opaque);
}

void witty_wl_set_opaque_and_commit(void *win_ptr, bool opaque) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->surface || !win->disp) return;
	if (witty_wl_sync_opaque_internal(win, opaque)) {
		wl_surface_commit(win->surface);
		if (win->disp->display) wl_display_flush(win->disp->display);
	}
}

void witty_wl_set_cursor_shape(void *win_ptr, uint32_t shape) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp) return;
	win->last_cursor_shape = shape;
	WittyWlDisplay *disp = win->disp;
	if (win->cursor_visible && win->pointer_inside && disp->cursor_shape_dev && disp->pointer_serial != 0) {
		wp_cursor_shape_device_v1_set_shape(disp->cursor_shape_dev, disp->pointer_serial, shape);
		if (disp->display) wl_display_flush(disp->display);
	}
}

void witty_wl_set_cursor_visible(void *win_ptr, bool visible) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || win->cursor_visible == visible) return;
	win->cursor_visible = visible;
	WittyWlDisplay *disp = win->disp;
	if (win->pointer_inside && disp->pointer && disp->pointer_serial != 0) {
		if (!visible) {
			wl_pointer_set_cursor(disp->pointer, disp->pointer_serial, NULL, 0, 0);
		} else if (disp->cursor_shape_dev && win->last_cursor_shape > 0) {
			wp_cursor_shape_device_v1_set_shape(disp->cursor_shape_dev, disp->pointer_serial, win->last_cursor_shape);
		}
		if (disp->display) wl_display_flush(disp->display);
	}
}

void witty_wl_set_ime_rect(void *win_ptr, int32_t x, int32_t y, int32_t width, int32_t height) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp) return;
	win->ime_rect_x = x;
	win->ime_rect_y = y;
	win->ime_rect_w = width > 1 ? width : 2;
	win->ime_rect_h = height > 1 ? height : 1;
	WittyWlDisplay *disp = win->disp;
	if (disp->text_input && disp->ime_focus == win && win->ime_enabled) {
		zwp_text_input_v3_set_cursor_rectangle(disp->text_input, win->ime_rect_x, win->ime_rect_y, win->ime_rect_w, win->ime_rect_h);
		zwp_text_input_v3_commit(disp->text_input);
		if (disp->display) wl_display_flush(disp->display);
	}
}

void witty_wl_set_ime_enabled(void *win_ptr, bool enabled) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !win->disp->text_input) return;
	win->ime_enabled = enabled;
	WittyWlDisplay *disp = win->disp;
	if (disp->ime_focus != win) return;
	if (enabled) {
		zwp_text_input_v3_enable(disp->text_input);
	} else {
		zwp_text_input_v3_disable(disp->text_input);
	}
	zwp_text_input_v3_commit(disp->text_input);
	if (disp->display) wl_display_flush(disp->display);
}

static int witty_pick_free_shm_slot(WittyWlWindow *win) {
	int count = win->slot_count;
	if (count <= 0) {
		return -1;
	}
	int start = win->next_slot % count;
	for (int attempt = 0; attempt < count; ++attempt) {
		int idx = (start + attempt) % count;
		if (!win->slots[idx].busy) {
			return idx;
		}
	}
	return -1;
}

int witty_wl_shm_acquire(void *win_ptr, uint32_t width, uint32_t height, bool opaque, uint32_t **out_pixels, bool *out_needs_full_sync) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !win->surface || !win->configured || width == 0 || height == 0 || !out_pixels) {
		return -1;
	}
	WittyWlDisplay *disp = win->disp;
	if (!witty_ensure_shm(win, width, height, opaque)) {
		return -1;
	}
	int slot_idx = witty_pick_free_shm_slot(win);
	if (slot_idx < 0) {
		wl_display_dispatch_pending(disp->display);
		slot_idx = witty_pick_free_shm_slot(win);
	}
	if (slot_idx < 0 && win->slot_count < 2) {
		if (witty_ensure_second_shm_slot(win)) {
			slot_idx = witty_pick_free_shm_slot(win);
		}
	}
	if (slot_idx < 0) {
		return -2;
	}
	*out_pixels = win->slots[slot_idx].pixels;
	if (out_needs_full_sync) {
		*out_needs_full_sync = win->slots[slot_idx].needs_full_sync;
	}
	return slot_idx;
}

int witty_wl_shm_commit(void *win_ptr, int slot_idx, int32_t logical_width, int32_t logical_height, bool opaque, const WittyWlRect *damage_rects, int n_rects) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !win->surface || slot_idx < 0 || slot_idx >= win->slot_count) {
		return -1;
	}
	WittyWlDisplay *disp = win->disp;
	WittyWlShmSlot *slot = &win->slots[slot_idx];
	if (!slot->buffer) {
		return -1;
	}
	slot->needs_full_sync = false;

	witty_wl_set_opaque(win, opaque);

	if (win->viewport && logical_width > 0 && logical_height > 0) {
		wl_surface_set_buffer_scale(win->surface, 1);
		wp_viewport_set_destination(win->viewport, logical_width, logical_height);
	} else {
		wl_surface_set_buffer_scale(win->surface, disp->int_scale > 0 ? disp->int_scale : 1);
	}

	wl_surface_attach(win->surface, slot->buffer, 0, 0);
	if (damage_rects && n_rects > 0) {
		for (int i = 0; i < n_rects; ++i) {
			wl_surface_damage_buffer(win->surface, damage_rects[i].x, damage_rects[i].y, damage_rects[i].width, damage_rects[i].height);
		}
	} else {
		wl_surface_damage_buffer(win->surface, 0, 0, (int32_t)win->shm_width, (int32_t)win->shm_height);
	}
	if (!win->frame_cb) {
		win->frame_cb = wl_surface_frame(win->surface);
		if (win->frame_cb) {
			wl_callback_add_listener(win->frame_cb, &witty_wl_frame_listener, win);
		}
	}
	if (win->disp && win->disp->presentation && !win->pres_feedback) {
		win->pres_feedback = wp_presentation_feedback(win->disp->presentation, win->surface);
		if (win->pres_feedback) {
			wp_presentation_feedback_add_listener(win->pres_feedback, &witty_pres_feedback_listener, win);
		}
	}
	slot->busy = true;
	win->front_slot = slot_idx;
	win->front_is_sparse = false;
	win->front_pixels = slot->pixels;
	win->next_slot = (slot_idx + 1) % (win->slot_count > 0 ? win->slot_count : 1);
	wl_surface_commit(win->surface);
	wl_display_flush(disp->display);
	return 0;
}

int witty_wl_present_bgra(void *win_ptr, const uint32_t *bgra, uint32_t width, uint32_t height, int32_t logical_width, int32_t logical_height, bool opaque) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !win->surface || !win->configured || !bgra || width == 0 || height == 0) {
		return -1;
	}
	if (!witty_ensure_shm(win, width, height, opaque)) {
		return -1;
	}

	/* Zero-copy memfd vertical scroll fast path when consecutive frames share
	 * dimensions and differ by a pure vertical row shift. */
	const uint32_t *prev_front = win->front_pixels
		? win->front_pixels
		: ((win->front_slot >= 0 && win->front_slot < win->slot_count) ? win->slots[win->front_slot].pixels : NULL);
	if (prev_front && width >= 64 && height >= 64) {
		int32_t scroll_rows = witty_wl_detect_vertical_scroll(prev_front, bgra, width, height);
		if (scroll_rows > 0 && (uint32_t)scroll_rows < height / 2) {
			int sidx = -1;
			for (int attempt = 0; attempt < 2; ++attempt) {
				int idx = (win->sparse_next_slot + attempt) & 1;
				if (!win->sparse_slots[idx].busy) {
					sidx = idx;
					break;
				}
			}
			if (sidx >= 0 && witty_ensure_sparse_shm(win, width, height, opaque)) {
				if (!win->front_is_sparse) {
					uint32_t *seed = witty_wl_sparse_pool_cur_pixels(&win->sparse_pool);
					if (seed) {
						memcpy(seed, prev_front, win->sparse_pool.frame_bytes);
					}
				}
				int other = 1 - sidx;
				if (win->sparse_slots[other].busy && win->sparse_slots[other].pixels) {
					win->sparse_pool.has_live_offset = true;
					win->sparse_pool.live_offset = (size_t)((const uint8_t *)win->sparse_slots[other].pixels - win->sparse_pool.map);
				} else {
					win->sparse_pool.has_live_offset = false;
					win->sparse_pool.live_offset = 0;
				}
				if (witty_wl_sparse_pool_scroll_up(&win->sparse_pool, bgra, (uint32_t)scroll_rows)) {
					if (win->sparse_slots[sidx].buffer) {
						wl_proxy_set_user_data((struct wl_proxy *)win->sparse_slots[sidx].buffer, NULL);
						wl_buffer_destroy(win->sparse_slots[sidx].buffer);
						win->sparse_slots[sidx].buffer = NULL;
					}
					uint32_t fmt = opaque ? WL_SHM_FORMAT_XRGB8888 : WL_SHM_FORMAT_ARGB8888;
					struct wl_buffer *buf = wl_shm_pool_create_buffer(
						win->sparse_shm_pool,
						(int32_t)win->sparse_pool.cur_offset,
						(int32_t)width,
						(int32_t)height,
						(int32_t)win->sparse_pool.stride,
						fmt);
					if (buf) {
						wl_buffer_add_listener(buf, &witty_wl_buffer_listener, &win->sparse_slots[sidx]);
						win->sparse_slots[sidx].buffer = buf;
						win->sparse_slots[sidx].pixels = witty_wl_sparse_pool_cur_pixels(&win->sparse_pool);
						win->sparse_slots[sidx].busy = true;
						win->sparse_next_slot = other;
						win->front_is_sparse = true;
						win->front_pixels = win->sparse_slots[sidx].pixels;
						win->slots[0].needs_full_sync = true;
						win->slots[1].needs_full_sync = true;

						witty_wl_set_opaque(win, opaque);
						if (win->viewport && logical_width > 0 && logical_height > 0) {
							wl_surface_set_buffer_scale(win->surface, 1);
							wp_viewport_set_destination(win->viewport, logical_width, logical_height);
						} else {
							wl_surface_set_buffer_scale(win->surface, win->disp->int_scale > 0 ? win->disp->int_scale : 1);
						}
						wl_surface_attach(win->surface, buf, 0, 0);
						wl_surface_damage_buffer(win->surface, 0, 0, (int32_t)width, (int32_t)height);
						if (!win->frame_cb) {
							win->frame_cb = wl_surface_frame(win->surface);
							if (win->frame_cb) {
								wl_callback_add_listener(win->frame_cb, &witty_wl_frame_listener, win);
							}
						}
						wl_surface_commit(win->surface);
						wl_display_flush(win->disp->display);
						return 0;
					}
				}
			}
		}
	}

	uint32_t *dst_pixels = NULL;
	bool needs_full_sync = true;
	int slot_idx = witty_wl_shm_acquire(win_ptr, width, height, opaque, &dst_pixels, &needs_full_sync);
	if (slot_idx == -2) {
		/* Both wl_shm buffers are held by compositor; caller defers present. */
		return 1;
	}
	if (slot_idx < 0 || !dst_pixels) {
		return -1;
	}

	const uint32_t *front = (win->front_slot >= 0 && win->front_slot < win->slot_count && win->front_slot != slot_idx)
		? win->slots[win->front_slot].pixels
		: NULL;
	WittyWlRect damage_rects[32];
	int n_rects = witty_wl_sync_shm_double_buffered(bgra, dst_pixels, front, width, height, needs_full_sync, damage_rects, 32);

	if (n_rects <= 0) {
		return 0;
	}
	return witty_wl_shm_commit(win_ptr, slot_idx, logical_width, logical_height, opaque, damage_rects, n_rects);
}

bool witty_wl_sparse_stats(void *win_ptr, uint64_t *zero_copy, uint64_t *hole_punches, uint64_t *wraps) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win) return false;
	if (zero_copy) *zero_copy = win->sparse_pool.zero_copy_scrolls;
	if (hole_punches) *hole_punches = win->sparse_pool.hole_punches;
	if (wraps) *wraps = win->sparse_pool.wraps;
	return win->sparse_shm_pool != NULL;
}

bool witty_wl_clipboard_write(void *win_ptr, const char *data, int32_t len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp) return false;
	WittyWlDisplay *disp = win->disp;
	if (!disp->data_device_mgr || !disp->data_device || disp->seat_serial == 0) {
		return false;
	}
	char *copy = (char *)malloc((size_t)(len > 0 ? len : 0) + 1);
	if (!copy) return false;
	if (len > 0 && data) memcpy(copy, data, (size_t)len);
	copy[len > 0 ? len : 0] = '\0';

	if (disp->data_source) {
		wl_data_source_destroy(disp->data_source);
		disp->data_source = NULL;
	}
	free(disp->clip_data);
	disp->clip_data = copy;
	disp->clip_len = len > 0 ? len : 0;

	disp->data_source = wl_data_device_manager_create_data_source(disp->data_device_mgr);
	if (!disp->data_source) return false;
	wl_data_source_add_listener(disp->data_source, &witty_data_source_listener, disp);
	wl_data_source_offer(disp->data_source, "text/plain;charset=utf-8");
	wl_data_source_offer(disp->data_source, "text/plain");
	wl_data_device_set_selection(disp->data_device, disp->data_source, disp->seat_serial);
	wl_display_flush(disp->display);
	return true;
}

int32_t witty_wl_clipboard_read(void *win_ptr, char *buf, int32_t max_len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !buf || max_len <= 0) return -1;
	WittyWlDisplay *disp = win->disp;
	if (!disp->selection_offer) {
		return -1;
	}
	const char *mime = NULL;
	if (disp->selection_offer_has_utf8) {
		mime = "text/plain;charset=utf-8";
	} else if (disp->selection_offer_has_text) {
		mime = "text/plain";
	} else {
		return -1;
	}
	int fds[2] = {-1, -1};
	if (pipe2(fds, O_CLOEXEC) != 0) {
		return -1;
	}
	wl_data_offer_receive(disp->selection_offer, mime, fds[1]);
	close(fds[1]);
	wl_display_flush(disp->display);

	int32_t total = witty_wl_read_offer_pipe(disp->display, fds[0], buf, max_len);
	close(fds[0]);
	return total;
}

bool witty_wl_primary_selection_write(void *win_ptr, const char *data, int32_t len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp) return false;
	WittyWlDisplay *disp = win->disp;
	if (!disp->primary_sel_mgr || !disp->primary_dev || disp->seat_serial == 0) {
		return false;
	}
	char *copy = (char *)malloc((size_t)(len > 0 ? len : 0) + 1);
	if (!copy) return false;
	if (len > 0 && data) memcpy(copy, data, (size_t)len);
	copy[len > 0 ? len : 0] = '\0';

	if (disp->primary_source) {
		zwp_primary_selection_source_v1_destroy(disp->primary_source);
		disp->primary_source = NULL;
	}
	free(disp->primary_data);
	disp->primary_data = copy;
	disp->primary_len = len > 0 ? len : 0;

	disp->primary_source = zwp_primary_selection_device_manager_v1_create_source(disp->primary_sel_mgr);
	if (!disp->primary_source) return false;
	zwp_primary_selection_source_v1_add_listener(disp->primary_source, &witty_primary_source_listener, disp);
	zwp_primary_selection_source_v1_offer(disp->primary_source, "text/plain;charset=utf-8");
	zwp_primary_selection_source_v1_offer(disp->primary_source, "text/plain");
	zwp_primary_selection_device_v1_set_selection(disp->primary_dev, disp->primary_source, disp->seat_serial);
	wl_display_flush(disp->display);
	return true;
}

int32_t witty_wl_primary_selection_read(void *win_ptr, char *buf, int32_t max_len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !buf || max_len <= 0) return -1;
	WittyWlDisplay *disp = win->disp;
	if (!disp->primary_offer) return -1;
	const char *mime = NULL;
	if (disp->primary_has_utf8) {
		mime = "text/plain;charset=utf-8";
	} else if (disp->primary_has_text) {
		mime = "text/plain";
	} else {
		return -1;
	}
	int fds[2] = {-1, -1};
	if (pipe2(fds, O_CLOEXEC) != 0) return -1;
	zwp_primary_selection_offer_v1_receive(disp->primary_offer, mime, fds[1]);
	close(fds[1]);
	wl_display_flush(disp->display);
	int32_t total = witty_wl_read_offer_pipe(disp->display, fds[0], buf, max_len);
	close(fds[0]);
	return total;
}

void witty_wl_set_blur(void *win_ptr, bool enabled) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->surface || !win->disp || !win->disp->bg_effect_mgr || !win->disp->compositor) return;
	win->bg_blur_enabled = enabled;
	if (enabled) {
		if (!win->bg_effect_surface) {
			win->bg_effect_surface = ext_background_effect_manager_v1_get_background_effect(win->disp->bg_effect_mgr, win->surface);
		}
		if (win->bg_effect_surface) {
			struct wl_region *reg = wl_compositor_create_region(win->disp->compositor);
			if (reg) {
				int32_t w = win->logical_w > 0 ? win->logical_w : INT32_MAX;
				int32_t h = win->logical_h > 0 ? win->logical_h : INT32_MAX;
				wl_region_add(reg, 0, 0, w, h);
				ext_background_effect_surface_v1_set_blur_region(win->bg_effect_surface, reg);
				wl_region_destroy(reg);
			}
		}
	} else if (win->bg_effect_surface) {
		ext_background_effect_surface_v1_set_blur_region(win->bg_effect_surface, NULL);
		ext_background_effect_surface_v1_destroy(win->bg_effect_surface);
		win->bg_effect_surface = NULL;
	}
	if (win->disp && win->disp->display) wl_display_flush(win->disp->display);
}

void witty_wl_set_tearing(void *win_ptr, bool enabled) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->surface || !win->disp || !win->disp->tearing_mgr) return;
	win->tearing_enabled = enabled;
	if (enabled) {
		if (!win->tearing_ctrl) {
			win->tearing_ctrl = wp_tearing_control_manager_v1_get_tearing_control(win->disp->tearing_mgr, win->surface);
		}
		if (win->tearing_ctrl) {
			wp_tearing_control_v1_set_presentation_hint(win->tearing_ctrl, WP_TEARING_CONTROL_V1_PRESENTATION_HINT_ASYNC);
		}
	} else if (win->tearing_ctrl) {
		wp_tearing_control_v1_set_presentation_hint(win->tearing_ctrl, WP_TEARING_CONTROL_V1_PRESENTATION_HINT_VSYNC);
	}
	if (win->disp->display) wl_display_flush(win->disp->display);
}

bool witty_wl_request_activation_token(void *win_ptr, const char *app_id, char *out_token, int32_t max_len) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !win->disp->xdg_activation || !out_token || max_len <= 1) return false;
	WittyWlDisplay *disp = win->disp;
	struct xdg_activation_token_v1 *tok = xdg_activation_v1_get_activation_token(disp->xdg_activation);
	if (!tok) return false;
	free(disp->activation_token_result);
	disp->activation_token_result = NULL;
	disp->activation_token_done = false;
	xdg_activation_token_v1_add_listener(tok, &witty_activation_token_listener, disp);
	if (app_id && app_id[0]) {
		xdg_activation_token_v1_set_app_id(tok, app_id);
	}
	if (disp->seat && disp->seat_serial != 0) {
		xdg_activation_token_v1_set_serial(tok, disp->seat_serial, disp->seat);
	}
	if (win->surface) {
		xdg_activation_token_v1_set_surface(tok, win->surface);
	}
	xdg_activation_token_v1_commit(tok);
	wl_display_roundtrip(disp->display);
	xdg_activation_token_v1_destroy(tok);
	if (disp->activation_token_done && disp->activation_token_result) {
		snprintf(out_token, (size_t)max_len, "%s", disp->activation_token_result);
		free(disp->activation_token_result);
		disp->activation_token_result = NULL;
		return true;
	}
	return false;
}

void witty_wl_activate_with_token(void *win_ptr, const char *token) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp || !win->disp->xdg_activation || !win->surface || !token || !token[0]) return;
	xdg_activation_v1_activate(win->disp->xdg_activation, token, win->surface);
	if (win->disp->display) wl_display_flush(win->disp->display);
}

uint64_t witty_wl_last_presentation_ns(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win ? win->last_pres_ns : 0;
}

bool witty_wl_has_primary_selection(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->primary_dev != NULL;
}

bool witty_wl_has_background_blur(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->bg_effect_mgr != NULL;
}

bool witty_wl_has_tearing_control(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->tearing_mgr != NULL;
}

bool witty_wl_has_presentation(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->presentation != NULL;
}

bool witty_wl_has_color_management(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->color_mgr != NULL;
}

bool witty_wl_has_xdg_activation(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->xdg_activation != NULL;
}

void witty_wl_wakeup(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp) return;
	witty_wl_display_wakeup(win->disp);
}

int witty_wl_display_poll_step(void *disp_ptr, int32_t timeout_ms) {
	WittyWlDisplay *disp = (WittyWlDisplay *)disp_ptr;
	if (!disp || !disp->display) return -1;

	while (wl_display_prepare_read(disp->display) != 0) {
		if (wl_display_dispatch_pending(disp->display) < 0) {
			return -1;
		}
	}
	if (wl_display_flush(disp->display) < 0 && errno != EAGAIN) {
		wl_display_cancel_read(disp->display);
		return -1;
	}

	struct pollfd fds[4];
	nfds_t nfds = 0;
	int wl_slot = (int)nfds;
	fds[nfds++] = (struct pollfd){ .fd = wl_display_get_fd(disp->display), .events = POLLIN, .revents = 0 };
	int wake_slot = -1;
	if (disp->wakeup_efd >= 0) {
		wake_slot = (int)nfds;
		fds[nfds++] = (struct pollfd){ .fd = disp->wakeup_efd, .events = POLLIN, .revents = 0 };
	}
	int rep_slot = -1;
	if (disp->repeat_timer_fd >= 0) {
		rep_slot = (int)nfds;
		fds[nfds++] = (struct pollfd){ .fd = disp->repeat_timer_fd, .events = POLLIN, .revents = 0 };
	}
	int ipc_slot = -1;
	if (disp->ipc_fd >= 0) {
		ipc_slot = (int)nfds;
		fds[nfds++] = (struct pollfd){ .fd = disp->ipc_fd, .events = POLLIN, .revents = 0 };
	}

	int pr = poll(fds, nfds, timeout_ms);
	if (pr < 0) {
		int saved = errno;
		wl_display_cancel_read(disp->display);
		return saved == EINTR ? 0 : -1;
	}

	if (fds[wl_slot].revents & POLLIN) {
		if (wl_display_read_events(disp->display) < 0) {
			return -1;
		}
	} else {
		wl_display_cancel_read(disp->display);
	}
	if (fds[wl_slot].revents & (POLLERR | POLLHUP)) {
		return -1;
	}

	if (wl_display_dispatch_pending(disp->display) < 0) {
		return -1;
	}

	int result = 0;
	if (wake_slot >= 0 && (fds[wake_slot].revents & POLLIN)) {
		uint64_t val = 0;
		while (read(disp->wakeup_efd, &val, sizeof(val)) > 0) {}
		result |= WITTY_WL_POLL_WAKE;
	}
	if (ipc_slot >= 0 && (fds[ipc_slot].revents & POLLIN)) {
		result |= WITTY_WL_POLL_IPC;
	}
	if (rep_slot >= 0 && (fds[rep_slot].revents & POLLIN)) {
		uint64_t expirations = 0;
		if (read(disp->repeat_timer_fd, &expirations, sizeof(expirations)) > 0 && disp->repeat_active) {
			witty_dispatch_xkb_key(disp, disp->repeat_keycode, disp->repeat_xkb_code, WITTY_XKB_KEY_DOWN, true);
		}
	}
	return result;
}

int witty_wl_poll_step(void *win_ptr, int32_t timeout_ms) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	if (!win || !win->disp) return -1;
	return witty_wl_display_poll_step(win->disp, timeout_ms);
}

bool witty_wl_has_fractional_scale(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->fractional_scale != NULL;
}

bool witty_wl_has_text_input(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->disp && win->disp->text_input != NULL;
}

bool witty_wl_frame_pending(void *win_ptr) {
	WittyWlWindow *win = (WittyWlWindow *)win_ptr;
	return win && win->frame_cb != NULL;
}

#endif /* __linux__ */
