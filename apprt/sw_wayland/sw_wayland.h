#ifndef WITTY_SW_WAYLAND_H
#define WITTY_SW_WAYLAND_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WittyWlRect {
	int32_t x;
	int32_t y;
	int32_t width;
	int32_t height;
} WittyWlRect;

/* Bitmask returned by witty_wl_display_poll_step() (>0 on wakeup/IPC, 0 idle, <0 error). */
enum {
	WITTY_WL_POLL_WAKE = 1,
	WITTY_WL_POLL_IPC = 2
};

typedef struct WittyWlCallbacks {
	void *user_data;
	void (*on_configure)(void *ud, int32_t width, int32_t height, bool activated, bool fullscreen, bool maximized);
	void (*on_close)(void *ud);
	void (*on_scale)(void *ud, double scale);
	void (*on_output_refresh)(void *ud, int32_t refresh_mhz);
	void (*on_key)(void *ud, uint32_t keysym, uint32_t keycode, uint32_t state, uint16_t mods, uint16_t consumed_mods, uint32_t unshifted_cp, const char *utf8, int32_t utf8_len, bool is_repeat);
	void (*on_pointer_motion)(void *ud, double x, double y);
	void (*on_pointer_button)(void *ud, uint32_t button, bool pressed);
	void (*on_pointer_axis)(void *ud, double dx, double dy, bool precision);
	void (*on_pointer_leave)(void *ud);
	void (*on_ime_preedit)(void *ud, const char *text, int32_t len);
	void (*on_ime_commit)(void *ud, const char *text, int32_t len);
	void (*on_frame_done)(void *ud);
	void (*on_drop_text)(void *ud, const char *text, int32_t len);
} WittyWlCallbacks;

/* Cursor shape enum values matching wp_cursor_shape_device_v1_shape */
enum {
	WITTY_WL_CURSOR_DEFAULT = 1,
	WITTY_WL_CURSOR_CONTEXT_MENU = 2,
	WITTY_WL_CURSOR_HELP = 3,
	WITTY_WL_CURSOR_POINTER = 4,
	WITTY_WL_CURSOR_PROGRESS = 5,
	WITTY_WL_CURSOR_WAIT = 6,
	WITTY_WL_CURSOR_CELL = 7,
	WITTY_WL_CURSOR_CROSSHAIR = 8,
	WITTY_WL_CURSOR_TEXT = 9,
	WITTY_WL_CURSOR_VERTICAL_TEXT = 10,
	WITTY_WL_CURSOR_ALIAS = 11,
	WITTY_WL_CURSOR_COPY = 12,
	WITTY_WL_CURSOR_MOVE = 13,
	WITTY_WL_CURSOR_NO_DROP = 14,
	WITTY_WL_CURSOR_NOT_ALLOWED = 15,
	WITTY_WL_CURSOR_GRAB = 16,
	WITTY_WL_CURSOR_GRABBING = 17,
	WITTY_WL_CURSOR_E_RESIZE = 18,
	WITTY_WL_CURSOR_N_RESIZE = 19,
	WITTY_WL_CURSOR_NE_RESIZE = 20,
	WITTY_WL_CURSOR_NW_RESIZE = 21,
	WITTY_WL_CURSOR_S_RESIZE = 22,
	WITTY_WL_CURSOR_SE_RESIZE = 23,
	WITTY_WL_CURSOR_SW_RESIZE = 24,
	WITTY_WL_CURSOR_W_RESIZE = 25,
	WITTY_WL_CURSOR_EW_RESIZE = 26,
	WITTY_WL_CURSOR_NS_RESIZE = 27,
	WITTY_WL_CURSOR_NESW_RESIZE = 28,
	WITTY_WL_CURSOR_NWSE_RESIZE = 29,
	WITTY_WL_CURSOR_COL_RESIZE = 30,
	WITTY_WL_CURSOR_ROW_RESIZE = 31,
	WITTY_WL_CURSOR_ZOOM_IN = 34,
	WITTY_WL_CURSOR_ZOOM_OUT = 35
};

/* Pure C helpers (usable directly in unit tests without a Wayland compositor). */
int witty_wl_sync_shm_dirty(const uint32_t *src, uint32_t *dst, uint32_t width, uint32_t height, bool full_sync, WittyWlRect *out_rects, int max_rects);
int witty_wl_sync_shm_double_buffered(const uint32_t *src, uint32_t *dst, const uint32_t *front, uint32_t width, uint32_t height, bool dst_full_sync, WittyWlRect *out_rects, int max_rects);
int32_t witty_wl_detect_vertical_scroll(const uint32_t *prev, const uint32_t *next, uint32_t width, uint32_t height);
void witty_wl_bgra_to_rgba(const uint32_t *bgra, uint8_t *rgba, uint64_t pixel_count);
int witty_wl_create_shm_fd(uint64_t size_bytes);
void *witty_wl_shm_mmap(int fd, uint64_t size_bytes);
void witty_wl_shm_munmap(void *ptr, uint64_t size_bytes);
void witty_wl_close_fd(int fd);

typedef struct WittyWlSparseScrollPool {
	int fd;
	uint8_t *map;
	size_t pool_bytes;
	size_t page_size;
	size_t cur_offset;
	size_t punched_up_to;
	uint32_t width;
	uint32_t height;
	size_t stride;
	size_t frame_bytes;
	bool hole_punch_ok;
	bool has_live_offset;
	size_t live_offset;
	uint64_t zero_copy_scrolls;
	uint64_t hole_punches;
	uint64_t wraps;
} WittyWlSparseScrollPool;

bool witty_wl_sparse_pool_init(WittyWlSparseScrollPool *pool, uint32_t width, uint32_t height, size_t pool_bytes);
void witty_wl_sparse_pool_deinit(WittyWlSparseScrollPool *pool);
uint32_t *witty_wl_sparse_pool_cur_pixels(const WittyWlSparseScrollPool *pool);
bool witty_wl_sparse_pool_scroll_up(WittyWlSparseScrollPool *pool, const uint32_t *next_frame, uint32_t scroll_rows);

/* Shared multi-window Wayland display connection API. */
void *witty_wl_display_init(char *err_buf, int err_buf_len);
void witty_wl_display_deinit(void *disp);
void witty_wl_display_set_ipc_fd(void *disp, int ipc_fd);
void witty_wl_display_wakeup(void *disp);
int witty_wl_display_poll_step(void *disp, int32_t timeout_ms);
uint32_t witty_wl_display_window_count(void *disp);
int32_t witty_wl_display_int_scale(void *disp);
int32_t witty_wl_display_refresh_mhz(void *disp);
bool witty_wl_display_term_signal_install(void *disp);
void witty_wl_display_term_signal_uninstall(void);
bool witty_wl_display_term_signal_take_pending(void);

/* Per-window API sharing a single WittyWlDisplay connection. */
void *witty_wl_window_create(void *disp, const char *app_id, const char *title, int32_t width, int32_t height, bool fullscreen, bool decorated, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len);
void witty_wl_window_destroy(void *win);
void *witty_wl_window_display(void *win);

/* Legacy single-window wrappers (own a private WittyWlDisplay). */
void *witty_wl_init(const char *app_id, const char *title, int32_t width, int32_t height, bool fullscreen, bool decorated, bool opaque, const WittyWlCallbacks *cbs, char *err_buf, int err_buf_len);
void witty_wl_deinit(void *win);

/* Window operations. */
void witty_wl_set_title(void *win, const char *title);
void witty_wl_set_fullscreen(void *win, bool fullscreen);
void witty_wl_set_maximized(void *win, bool maximized);
void witty_wl_set_opaque(void *win, bool opaque);
void witty_wl_set_opaque_and_commit(void *win, bool opaque);
bool witty_wl_opaque_region_dims(bool opaque, int32_t width, int32_t height, int32_t *out_w, int32_t *out_h);
bool witty_wl_sigusr2_install(void *win);
bool witty_wl_display_sigusr2_install(void *disp);
void witty_wl_sigusr2_uninstall(void);
bool witty_wl_sigusr2_take_pending(void);
void witty_wl_set_cursor_shape(void *win, uint32_t shape);
void witty_wl_set_cursor_visible(void *win, bool visible);
void witty_wl_set_ime_rect(void *win, int32_t x, int32_t y, int32_t width, int32_t height);
void witty_wl_set_ime_enabled(void *win, bool enabled);
int witty_wl_present_bgra(void *win, const uint32_t *bgra, uint32_t width, uint32_t height, int32_t logical_width, int32_t logical_height, bool opaque);
int witty_wl_shm_acquire(void *win, uint32_t width, uint32_t height, bool opaque, uint32_t **out_pixels, bool *out_needs_full_sync);
int witty_wl_shm_commit(void *win, int slot_idx, int32_t logical_width, int32_t logical_height, bool opaque, const WittyWlRect *damage_rects, int n_rects);
bool witty_wl_sparse_stats(void *win, uint64_t *zero_copy, uint64_t *hole_punches, uint64_t *wraps);
bool witty_wl_clipboard_write(void *win, const char *data, int32_t len);
int32_t witty_wl_clipboard_read(void *win, char *buf, int32_t max_len);
bool witty_wl_primary_selection_write(void *win, const char *data, int32_t len);
int32_t witty_wl_primary_selection_read(void *win, char *buf, int32_t max_len);
int32_t witty_wl_format_uri_list_for_shell(const char *uri_list, int32_t len, char *out, int32_t out_cap);
void witty_wl_set_blur(void *win, bool enabled);
void witty_wl_set_tearing(void *win, bool enabled);
bool witty_wl_request_activation_token(void *win, const char *app_id, char *out_token, int32_t max_len);
void witty_wl_activate_with_token(void *win, const char *token);
uint64_t witty_wl_last_presentation_ns(void *win);
void witty_wl_wakeup(void *win);
int witty_wl_poll_step(void *win, int32_t timeout_ms);
bool witty_wl_has_fractional_scale(void *win);
bool witty_wl_has_text_input(void *win);
bool witty_wl_has_primary_selection(void *win);
bool witty_wl_has_background_blur(void *win);
bool witty_wl_has_tearing_control(void *win);
bool witty_wl_has_presentation(void *win);
bool witty_wl_has_color_management(void *win);
bool witty_wl_has_xdg_activation(void *win);
bool witty_wl_display_has_layer_shell(void *disp);
bool witty_wl_has_layer_shell(void *win);
bool witty_wl_layer_shell_is_visible(void *win);
bool witty_wl_layer_shell_set_visible(void *win, bool visible, uint32_t anchor, uint32_t width, uint32_t height, int32_t exclusive_zone, uint32_t keyboard_interactivity, const char *namespace_name);
bool witty_wl_layer_shell_toggle(void *win, uint32_t anchor, uint32_t width, uint32_t height, int32_t exclusive_zone, uint32_t keyboard_interactivity, const char *namespace_name);
bool witty_wl_frame_pending(void *win);

#ifdef __cplusplus
}
#endif

#endif
