#include <assert.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <witty/vt.h>

_Static_assert(sizeof(WittySearchOptions) == (sizeof(size_t) == 8 ? 16 : 12),
               "WittySearchOptions ABI size mismatch");
_Static_assert(sizeof(WittySearchMatch) == (sizeof(size_t) == 8 ? 24 : 20),
               "WittySearchMatch ABI size mismatch");
_Static_assert(sizeof(WittySelectionRange) == (sizeof(size_t) == 8 ? 32 : 24),
               "WittySelectionRange ABI size mismatch");
_Static_assert(sizeof(WittyGridCoord) == (sizeof(size_t) == 8 ? 16 : 12),
               "WittyGridCoord ABI size mismatch");
_Static_assert(sizeof(WittyImageInfo) == (sizeof(size_t) == 8 ? 48 : 40),
               "WittyImageInfo ABI size mismatch");
_Static_assert(sizeof(WittyImagePlacement) == (sizeof(size_t) == 8 ? 48 : 44),
               "WittyImagePlacement ABI size mismatch");

int main(void) {
  WittyTerminal term = NULL;
  WittyTerminalOptions opts = {
      .cols = 24,
      .rows = 4,
      .max_scrollback_bytes = 256 * 1024,
  };
  assert(witty_vt_terminal_new(NULL, &opts, &term) == WITTY_SUCCESS);
  assert(term != NULL);

  const char *stream =
      "Alpha beta\r\nalpha Witty\r\n"
      "\x1b_Ga=T,f=24,s=1,v=1,i=7;/wAA\x1b\\";
  assert(witty_vt_terminal_feed(term, (const uint8_t *)stream, strlen(stream)) ==
         WITTY_SUCCESS);

  /* Search */
  WittySearch search = NULL;
  assert(witty_vt_search_new(NULL, term, &search) == WITTY_SUCCESS);
  WittySearchOptions sopts = WITTY_INIT_SIZED(WittySearchOptions);
  sopts.case_sensitive = false;
  assert(witty_vt_search_set_query(search, "alpha", 5, &sopts) == WITTY_SUCCESS);
  assert(witty_vt_search_match_count(search) == 2);
  WittySearchMatch match = WITTY_INIT_SIZED(WittySearchMatch);
  assert(witty_vt_search_get_match(search, 1, &match));
  assert(match.valid && match.row == 1 && match.start_col == 0 &&
         match.end_col == 5);
  witty_vt_search_free(search);

  /* Selection */
  WittySelectionRange sel = WITTY_INIT_SIZED(WittySelectionRange);
  sel.start_row = 1;
  sel.end_row = 1;
  sel.start_col = 7;
  sel.end_col = 7;
  sel.mode = WITTY_SELECTION_WORD;
  sel.active = true;
  assert(witty_vt_selection_set(term, &sel) == WITTY_SUCCESS);
  WittySelectionRange sel_out = WITTY_INIT_SIZED(WittySelectionRange);
  assert(witty_vt_selection_get(term, &sel_out) == WITTY_SUCCESS);
  assert(sel_out.active && sel_out.mode == WITTY_SELECTION_WORD &&
         sel_out.start_row == 1 && sel_out.start_col == 6 &&
         sel_out.end_col == 10);
  witty_vt_selection_clear(term);
  assert(witty_vt_selection_get(term, &sel_out) == WITTY_SUCCESS);
  assert(!sel_out.active);

  /* Tracked grid reference */
  WittyGridRef ref = NULL;
  assert(witty_vt_grid_ref_track(term, 1, 6, &ref) == WITTY_SUCCESS);
  WittyGridCoord coord = WITTY_INIT_SIZED(WittyGridCoord);
  assert(witty_vt_grid_ref_resolve(ref, &coord) == WITTY_SUCCESS);
  assert(coord.valid && coord.row == 1 && coord.col == 6);
  witty_vt_grid_ref_untrack(ref);

  /* Kitty graphics metadata */
  assert(witty_vt_kitty_image_count(term) == 1);
  WittyImageInfo info = WITTY_INIT_SIZED(WittyImageInfo);
  assert(witty_vt_kitty_image_get(term, 7, &info) == WITTY_SUCCESS);
  assert(info.image_id == 7 && info.width == 1 && info.height == 1);
  size_t cursor = 0;
  WittyImagePlacement placement = WITTY_INIT_SIZED(WittyImagePlacement);
  assert(witty_vt_kitty_next_placement(term, &cursor, &placement));
  assert(placement.image_id == 7);
  assert(!witty_vt_kitty_next_placement(term, &cursor, &placement));

  /* RenderState lock-split */
  WittyRenderState rs = NULL;
  assert(witty_vt_render_state_new(NULL, &rs) == WITTY_SUCCESS);
  assert(witty_vt_render_state_begin_update(rs, term) == WITTY_SUCCESS);
  assert(witty_vt_render_state_begin_update(rs, term) == WITTY_INVALID_VALUE);
  WittyRenderInfo rinfo;
  assert(witty_vt_render_state_get_info(rs, &rinfo) == WITTY_SUCCESS);
  assert(rinfo.cols == 24 && rinfo.rows == 4);
  assert(witty_vt_render_state_end_update(rs) == WITTY_SUCCESS);
  assert(witty_vt_render_state_end_update(rs) == WITTY_INVALID_VALUE);
  witty_vt_render_state_free(rs);

  witty_vt_terminal_free(term);
  printf("tier3 ok\n");
  return 0;
}
