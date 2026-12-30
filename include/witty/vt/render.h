/**
 * @file render.h
 *
 * Incremental render state, viewport snapshot, and dirty-row C ABI.
 */

#ifndef WITTY_VT_RENDER_H
#define WITTY_VT_RENDER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <witty/vt/allocator.h>
#include <witty/vt/color.h>
#include <witty/vt/result.h>
#include <witty/vt/terminal.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WittyRenderState* WittyRenderState;

typedef enum {
  WITTY_RENDER_DIRTY_NONE = 0,
  WITTY_RENDER_DIRTY_PARTIAL = 1,
  WITTY_RENDER_DIRTY_FULL = 2,
} WittyRenderDirty;

typedef struct {
  uint16_t cols;
  uint16_t rows;
  WittyRenderDirty dirty;
  uint16_t dirty_row_min;
  uint16_t dirty_row_max;
  WittyScreen screen;
  WittyTerminalCursor cursor;
  GhosttyColorRgb fg_rgb;
  bool has_dirty_rows;
  GhosttyColorRgb bg_rgb;
  bool has_cursor_rgb;
  GhosttyColorRgb cursor_rgb;
  uint8_t reserved;
} WittyRenderInfo;

typedef struct {
  uint16_t cell_count;
  uint16_t selection_start;
  uint16_t selection_end;
  bool dirty;
  bool wrap;
  bool wrap_continuation;
  bool has_selection;
  uint8_t semantic_prompt;
  uint8_t reserved;
} WittyRenderRowInfo;

GhosttyResult witty_vt_render_state_new(const GhosttyAllocator* allocator,
                                        WittyRenderState* out);

void witty_vt_render_state_free(WittyRenderState state);

GhosttyResult witty_vt_render_state_update(WittyRenderState state,
                                           WittyTerminal term);

GhosttyResult witty_vt_render_state_get_info(WittyRenderState state,
                                             WittyRenderInfo* out);

GhosttyResult witty_vt_render_state_get_dirty_rows(WittyRenderState state,
                                                   bool* out_dirty_flags,
                                                   size_t len);

/**
 * Iterate dirty rows incrementally starting from `*cursor` (initialize to 0).
 * Sets `*out_y` (if non-NULL) and `*out_info` (if non-NULL) for the next dirty
 * row, advances `*cursor`, and returns true; returns false when exhausted.
 */
bool witty_vt_render_state_next_dirty_row(WittyRenderState state,
                                          size_t* cursor,
                                          uint16_t* out_y,
                                          WittyRenderRowInfo* out_info);

void witty_vt_render_state_clear_dirty(WittyRenderState state);

GhosttyResult witty_vt_render_state_get_row(WittyRenderState state,
                                            uint16_t y,
                                            WittyRenderRowInfo* out);

GhosttyResult witty_vt_render_state_get_row_cells(WittyRenderState state,
                                                  uint16_t y,
                                                  WittyCell* out_cells,
                                                  size_t max_cells,
                                                  size_t* out_count);

GhosttyResult witty_vt_render_state_get_cell_grapheme(WittyRenderState state,
                                                      uint16_t x,
                                                      uint16_t y,
                                                      uint32_t* out_cps,
                                                      size_t max_cps,
                                                      size_t* out_count);

GhosttyResult witty_vt_render_state_get_palette(WittyRenderState state,
                                                GhosttyColorRgb* out_256);

/**
 * Convenience helper that updates `state` from `term` and populates `out`.
 */
GhosttyResult witty_vt_terminal_snapshot(WittyTerminal term,
                                         WittyRenderState state,
                                         WittyRenderInfo* out);

#ifndef WITTY_INIT_SIZED
#define WITTY_INIT_SIZED(T) { .size = sizeof(T) }
#endif

/**
 * Opaque 128-bit stable row identifier preserved across scrollback appends.
 */
typedef struct {
  uint64_t lo;
  uint64_t hi;
} WittyRowId;

/**
 * Lock-split render state update API matching Witty's internal RenderState.
 */
GhosttyResult witty_vt_render_state_begin_update(WittyRenderState state,
                                                 WittyTerminal term);

GhosttyResult witty_vt_render_state_end_update(WittyRenderState state);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_RENDER_H */
