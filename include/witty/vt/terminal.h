/**
 * @file terminal.h
 *
 * Full terminal emulator engine C ABI for libwitty-vt.
 */

#ifndef WITTY_VT_TERMINAL_H
#define WITTY_VT_TERMINAL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <witty/vt/allocator.h>
#include <witty/vt/color.h>
#include <witty/vt/key/encoder.h>
#include <witty/vt/result.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WittyTerminal* WittyTerminal;

#define WITTY_TERMINAL_OPT_HAS_FG_RGB (1u << 0)
#define WITTY_TERMINAL_OPT_HAS_BG_RGB (1u << 1)
#define WITTY_TERMINAL_OPT_HAS_CURSOR_RGB (1u << 2)
#define WITTY_TERMINAL_OPT_NO_SCROLLBACK (1u << 3)

#define WITTY_TERMINAL_MAX_COLS 4096u
#define WITTY_TERMINAL_MAX_ROWS 4096u
#define WITTY_TERMINAL_MAX_CELLS 1000000u

#ifndef WITTY_INIT_SIZED
#define WITTY_INIT_SIZED(T) { .size = sizeof(T) }
#endif

typedef enum {
  WITTY_WRITE_BOUNDARY_NONE = 0u,
  WITTY_WRITE_BOUNDARY_GROUND = (1u << 0),
  WITTY_WRITE_BOUNDARY_OSC_START = (1u << 1),
  WITTY_WRITE_BOUNDARY_OSC_END = (1u << 2),
  WITTY_WRITE_BOUNDARY_APC_START = (1u << 3),
  WITTY_WRITE_BOUNDARY_APC_END = (1u << 4),
  WITTY_WRITE_BOUNDARY_DCS_START = (1u << 5),
  WITTY_WRITE_BOUNDARY_DCS_END = (1u << 6),
  WITTY_WRITE_BOUNDARY_BEL = (1u << 7),
  WITTY_WRITE_BOUNDARY_LF = (1u << 8),
} WittyWriteBoundary;

typedef struct {
  size_t size;
  size_t bytes_consumed;
  uint32_t boundary;
  bool stopped;
  uint8_t reserved[3];
} WittyWriteResult;

typedef struct {
  size_t size;
  uint64_t total_bytes;
  uint64_t primary_bytes;
  uint64_t primary_grid_bytes;
  uint64_t primary_scrollback_bytes;
  uint64_t primary_cold_bytes;
  uint64_t alternate_bytes;
  uint64_t placement_bytes;
  uint64_t page_count;
  uint64_t cold_page_count;
  uint64_t scrollback_rows;
  uint32_t kitty_image_count;
  uint32_t kitty_placement_count;
} WittyMemoryUsage;

typedef enum {
  WITTY_SCREEN_PRIMARY = 0,
  WITTY_SCREEN_ALTERNATE = 1,
} WittyScreen;

typedef enum {
  WITTY_CURSOR_STYLE_BAR = 0,
  WITTY_CURSOR_STYLE_BLOCK = 1,
  WITTY_CURSOR_STYLE_UNDERLINE = 2,
  WITTY_CURSOR_STYLE_BLOCK_HOLLOW = 3,
} WittyCursorStyle;

typedef enum {
  WITTY_MOUSE_EVENTS_NONE = 0,
  WITTY_MOUSE_EVENTS_X10 = 1,
  WITTY_MOUSE_EVENTS_NORMAL = 2,
  WITTY_MOUSE_EVENTS_BUTTON = 3,
  WITTY_MOUSE_EVENTS_ANY = 4,
} WittyMouseEvents;

typedef enum {
  WITTY_MOUSE_FORMAT_X10 = 0,
  WITTY_MOUSE_FORMAT_UTF8 = 1,
  WITTY_MOUSE_FORMAT_SGR = 2,
  WITTY_MOUSE_FORMAT_URXVT = 3,
  WITTY_MOUSE_FORMAT_SGR_PIXELS = 4,
} WittyMouseFormat;

typedef enum {
  WITTY_COLOR_KIND_NONE = 0,
  WITTY_COLOR_KIND_PALETTE = 1,
  WITTY_COLOR_KIND_RGB = 2,
} WittyColorKind;

typedef enum {
  WITTY_CELL_WIDE_NARROW = 0,
  WITTY_CELL_WIDE_WIDE = 1,
  WITTY_CELL_WIDE_SPACER_TAIL = 2,
  WITTY_CELL_WIDE_SPACER_HEAD = 3,
} WittyCellWide;

#define WITTY_CELL_FLAG_BOLD (1u << 0)
#define WITTY_CELL_FLAG_ITALIC (1u << 1)
#define WITTY_CELL_FLAG_FAINT (1u << 2)
#define WITTY_CELL_FLAG_BLINK (1u << 3)
#define WITTY_CELL_FLAG_INVERSE (1u << 4)
#define WITTY_CELL_FLAG_INVISIBLE (1u << 5)
#define WITTY_CELL_FLAG_STRIKETHROUGH (1u << 6)
#define WITTY_CELL_FLAG_OVERLINE (1u << 7)
#define WITTY_CELL_FLAG_HAS_GRAPHEME (1u << 8)
#define WITTY_CELL_FLAG_HAS_HYPERLINK (1u << 9)
#define WITTY_CELL_FLAG_PROTECTED (1u << 10)
#define WITTY_CELL_FLAG_SELECTED (1u << 11)

typedef struct {
  uint16_t cols;
  uint16_t rows;
  uint32_t flags;
  size_t max_scrollback_bytes;
  size_t max_scrollback_lines;
  GhosttyColorRgb fg_rgb;
  GhosttyColorRgb bg_rgb;
  GhosttyColorRgb cursor_rgb;
  uint8_t reserved[7];
} WittyTerminalOptions;

typedef struct {
  uint16_t x;
  uint16_t y;
  WittyCursorStyle style;
  bool visible;
  bool blinking;
  bool wide_tail;
  bool password_input;
  bool in_viewport;
  uint8_t reserved[3];
} WittyTerminalCursor;

typedef struct {
  bool cursor_keys;
  bool keypad_keys;
  bool ignore_keypad_with_numlock;
  bool alt_esc_prefix;
  bool modify_other_keys_2;
  bool bracketed_paste;
  bool alt_screen;
  bool focus_event;
  bool synchronized_output;
  bool wraparound;
  bool origin;
  bool insert_mode;
  bool reverse_colors;
  bool cursor_visible;
  bool cursor_blinking;
  bool grapheme_cluster;
  WittyMouseEvents mouse_event;
  WittyMouseFormat mouse_format;
} WittyTerminalModes;

typedef struct {
  uint32_t codepoint;
  GhosttyColorRgb fg;
  uint8_t fg_kind;
  GhosttyColorRgb bg;
  uint8_t bg_kind;
  GhosttyColorRgb underline_rgb;
  uint8_t underline_kind;
  uint8_t fg_palette;
  uint8_t bg_palette;
  uint8_t underline_palette;
  uint8_t wide;
  uint8_t underline_style;
  uint8_t semantic_content;
  uint16_t style_flags;
} WittyCell;

/**
 * Create a new terminal instance.
 *
 * When opts is NULL or both opts->cols and opts->rows are 0, defaults to 80x24.
 * Returns WITTY_INVALID_VALUE if only one of cols/rows is 0, or if the viewport
 * exceeds WITTY_TERMINAL_MAX_COLS (4096), WITTY_TERMINAL_MAX_ROWS (4096), or
 * cols * rows > WITTY_TERMINAL_MAX_CELLS (1000000).
 */
GhosttyResult witty_vt_terminal_new(const GhosttyAllocator* allocator,
                                    const WittyTerminalOptions* opts,
                                    WittyTerminal* out);

void witty_vt_terminal_free(WittyTerminal term);

void witty_vt_terminal_reset(WittyTerminal term);

GhosttyResult witty_vt_terminal_feed(WittyTerminal term,
                                     const uint8_t* bytes,
                                     size_t len);

/**
 * Feed VT bytes into `term`, stopping immediately at the first requested
 * boundary in `boundary_mask` (or after consuming all `len` bytes).
 *
 * Initialize `out` with WITTY_INIT_SIZED(WittyWriteResult) or zero-initialize.
 */
GhosttyResult witty_vt_terminal_write_until(WittyTerminal term,
                                            const uint8_t* bytes,
                                            size_t len,
                                            uint32_t boundary_mask,
                                            WittyWriteResult* out);

typedef void (*WittyTerminalReplyFn)(void* ctx, const uint8_t* data, size_t len);

/**
 * Register a callback invoked synchronously whenever the terminal emits a VT
 * query response (DA1/DA2, DSR/CPR, DECRPM, XTVERSION, Kitty keyboard query,
 * size report). Pass NULL to buffer replies internally for draining via
 * witty_vt_terminal_drain_replies().
 */
void witty_vt_terminal_set_reply_callback(WittyTerminal term,
                                          WittyTerminalReplyFn cb,
                                          void* ctx);

/**
 * Return the number of buffered reply bytes waiting to be drained.
 */
size_t witty_vt_terminal_reply_pending(WittyTerminal term);

/**
 * Drain buffered VT query reply bytes into `out_buf`.
 * Returns WITTY_OUT_OF_MEMORY and writes the required byte count into `*out_len`
 * without consuming buffered bytes if `out_buf == NULL` or `out_buf_size < pending`.
 */
GhosttyResult witty_vt_terminal_drain_replies(WittyTerminal term,
                                              uint8_t* out_buf,
                                              size_t out_buf_size,
                                              size_t* out_len);

/**
 * Read active viewport dirty-row flags directly from the terminal screen.
 * `len` must be at least the viewport row count (`out_dirty_flags[0..rows-1]`).
 */
GhosttyResult witty_vt_terminal_dirty_rows(WittyTerminal term,
                                           bool* out_dirty_flags,
                                           size_t len);

/**
 * Clear active viewport and terminal dirty flags.
 */
void witty_vt_terminal_clear_dirty(WittyTerminal term);

/**
 * Query honest resident/cold/placement memory usage accounting for `term`.
 *
 * Initialize `out` with WITTY_INIT_SIZED(WittyMemoryUsage) or zero-initialize.
 */
GhosttyResult witty_vt_memory_usage(WittyTerminal term, WittyMemoryUsage* out);

/**
 * Resize the terminal viewport.
 *
 * Returns WITTY_INVALID_VALUE if cols == 0, rows == 0, cols > WITTY_TERMINAL_MAX_COLS
 * (4096), rows > WITTY_TERMINAL_MAX_ROWS (4096), or
 * (size_t)cols * (size_t)rows > WITTY_TERMINAL_MAX_CELLS (1000000).
 */
GhosttyResult witty_vt_terminal_resize(WittyTerminal term,
                                       uint16_t cols,
                                       uint16_t rows);

void witty_vt_terminal_get_size(WittyTerminal term,
                                uint16_t* cols,
                                uint16_t* rows);

WittyScreen witty_vt_terminal_active_screen(WittyTerminal term);

GhosttyResult witty_vt_terminal_get_cursor(WittyTerminal term,
                                           WittyTerminalCursor* out);

/**
 * Borrow the current window title (set by OSC 0/2).
 * Valid until the next call to witty_vt_terminal_feed, reset, or free.
 */
const char* witty_vt_terminal_get_title(WittyTerminal term, size_t* out_len);
const char* witty_vt_terminal_title(WittyTerminal term, size_t* out_len);

/**
 * Borrow the current working directory URI/path (set by OSC 7).
 * Valid until the next call to witty_vt_terminal_feed, reset, or free.
 */
const char* witty_vt_terminal_get_cwd(WittyTerminal term, size_t* out_len);
const char* witty_vt_terminal_cwd(WittyTerminal term, size_t* out_len);

bool witty_vt_terminal_get_mode(WittyTerminal term,
                                uint16_t mode,
                                bool ansi,
                                bool* out_enabled);

GhosttyResult witty_vt_terminal_get_modes(WittyTerminal term,
                                          WittyTerminalModes* out);
GhosttyResult witty_vt_terminal_modes(WittyTerminal term,
                                      WittyTerminalModes* out);

size_t witty_vt_terminal_scrollback_rows(WittyTerminal term);
size_t witty_vt_terminal_scrollback(WittyTerminal term);

size_t witty_vt_terminal_total_rows(WittyTerminal term);

GhosttyResult witty_vt_terminal_scroll_viewport(WittyTerminal term,
                                                int32_t delta);

GhosttyResult witty_vt_terminal_scroll_to_top(WittyTerminal term);

GhosttyResult witty_vt_terminal_scroll_to_bottom(WittyTerminal term);

GhosttyResult witty_vt_terminal_scrollback_line(WittyTerminal term,
                                                size_t row_index,
                                                WittyCell* out_cells,
                                                size_t max_cells,
                                                size_t* out_len);

GhosttyResult witty_vt_terminal_scrollback_text(WittyTerminal term,
                                                size_t row_index,
                                                char* out_buf,
                                                size_t out_buf_size,
                                                size_t* out_len);

void witty_vt_terminal_set_key_encoder_opts(WittyTerminal term,
                                            GhosttyKeyEncoder encoder);

uint64_t witty_vt_terminal_bell_count(WittyTerminal term);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_TERMINAL_H */
