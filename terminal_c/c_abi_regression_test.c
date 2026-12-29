#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <witty/witty.h>

_Static_assert(WITTY_VT_ABI_VERSION == 0x00010000u, "ABI version mismatch");
_Static_assert(sizeof(GhosttyResult) == 4, "GhosttyResult size");
_Static_assert(GHOSTTY_SGR_ATTR_UNSET == 0, "SGR UNSET");
_Static_assert(GHOSTTY_SGR_ATTR_UNKNOWN == 1, "SGR UNKNOWN");
_Static_assert(GHOSTTY_SGR_ATTR_BOLD == 2, "SGR BOLD");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_BOLD == 3, "SGR RESET_BOLD");
_Static_assert(GHOSTTY_SGR_ATTR_ITALIC == 4, "SGR ITALIC");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_ITALIC == 5, "SGR RESET_ITALIC");
_Static_assert(GHOSTTY_SGR_ATTR_FAINT == 6, "SGR FAINT");
_Static_assert(GHOSTTY_SGR_ATTR_UNDERLINE == 7, "SGR UNDERLINE");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_UNDERLINE == 8, "SGR RESET_UNDERLINE");
_Static_assert(GHOSTTY_SGR_ATTR_UNDERLINE_COLOR == 9, "SGR UNDERLINE_COLOR");
_Static_assert(GHOSTTY_SGR_ATTR_UNDERLINE_COLOR_256 == 10, "SGR UNDERLINE_COLOR_256");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_UNDERLINE_COLOR == 11, "SGR RESET_UNDERLINE_COLOR");
_Static_assert(GHOSTTY_SGR_ATTR_OVERLINE == 12, "SGR OVERLINE");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_OVERLINE == 13, "SGR RESET_OVERLINE");
_Static_assert(GHOSTTY_SGR_ATTR_BLINK == 14, "SGR BLINK");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_BLINK == 15, "SGR RESET_BLINK");
_Static_assert(GHOSTTY_SGR_ATTR_INVERSE == 16, "SGR INVERSE");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_INVERSE == 17, "SGR RESET_INVERSE");
_Static_assert(GHOSTTY_SGR_ATTR_INVISIBLE == 18, "SGR INVISIBLE");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_INVISIBLE == 19, "SGR RESET_INVISIBLE");
_Static_assert(GHOSTTY_SGR_ATTR_STRIKETHROUGH == 20, "SGR STRIKETHROUGH");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_STRIKETHROUGH == 21, "SGR RESET_STRIKETHROUGH");
_Static_assert(GHOSTTY_SGR_ATTR_DIRECT_COLOR_FG == 22, "SGR DIRECT_COLOR_FG");
_Static_assert(GHOSTTY_SGR_ATTR_DIRECT_COLOR_BG == 23, "SGR DIRECT_COLOR_BG");
_Static_assert(GHOSTTY_SGR_ATTR_BG_8 == 24, "SGR BG_8");
_Static_assert(GHOSTTY_SGR_ATTR_FG_8 == 25, "SGR FG_8 must be 25");
_Static_assert(WITTY_SGR_ATTR_FG_8 == 25, "WITTY SGR FG_8 must be 25");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_FG == 26, "SGR RESET_FG");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_BG == 27, "SGR RESET_BG");
_Static_assert(GHOSTTY_SGR_ATTR_BRIGHT_BG_8 == 28, "SGR BRIGHT_BG_8");
_Static_assert(GHOSTTY_SGR_ATTR_BRIGHT_FG_8 == 29, "SGR BRIGHT_FG_8");
_Static_assert(GHOSTTY_SGR_ATTR_BG_256 == 30, "SGR BG_256");
_Static_assert(GHOSTTY_SGR_ATTR_FG_256 == 31, "SGR FG_256");
_Static_assert(sizeof(GhosttySgrUnknown) == 4 * sizeof(void *), "SgrUnknown layout");
_Static_assert(sizeof(GhosttySgrAttributeValue) == 64, "SgrAttributeValue layout");
_Static_assert(sizeof(GhosttySgrAttribute) == 72, "SgrAttribute layout");
_Static_assert(offsetof(GhosttySgrAttribute, tag) == 0, "SgrAttribute.tag offset");
_Static_assert(offsetof(GhosttySgrAttribute, value) == 8, "SgrAttribute.value offset");
_Static_assert(sizeof(WittyTerminalOptions) == 40, "WittyTerminalOptions layout");
_Static_assert(sizeof(WittyTerminalCursor) == 16, "WittyTerminalCursor layout");
_Static_assert(sizeof(WittyTerminalModes) == 24, "WittyTerminalModes layout");
_Static_assert(sizeof(WittyCell) == 24, "WittyCell layout");
_Static_assert(sizeof(WittyRenderInfo) == 44, "WittyRenderInfo layout");
_Static_assert(sizeof(WittyRenderRowInfo) == 12, "WittyRenderRowInfo layout");
_Static_assert(sizeof(WittyFormatterOptions) == 16, "WittyFormatterOptions layout");
_Static_assert(sizeof(WittyWriteResult) == 2 * sizeof(size_t) + 8, "WittyWriteResult layout");
_Static_assert(sizeof(WittyMemoryUsage) == sizeof(size_t) + 10 * sizeof(uint64_t) + 2 * sizeof(uint32_t), "WittyMemoryUsage layout");
_Static_assert(sizeof(WittySnapshotOptions) == sizeof(size_t) + 8, "WittySnapshotOptions layout");
_Static_assert(sizeof(WittyAllocator) == 2 * sizeof(void *), "WittyAllocator layout");
_Static_assert(sizeof(WittyAllocatorVtable) == 4 * sizeof(void *), "WittyAllocatorVtable layout");

typedef struct {
  atomic_size_t allocs;
  atomic_size_t frees;
  atomic_size_t live_bytes;
} AllocTracker;

static void *tracked_alloc(void *ctx, size_t len, uint8_t alignment, uintptr_t ret_addr) {
  (void)ret_addr;
  AllocTracker *tr = (AllocTracker *)ctx;
  size_t align = alignment < 16 ? ((size_t)1 << alignment) : sizeof(void *);
  if (align < sizeof(void *)) align = sizeof(void *);
  size_t sz = len == 0 ? 1 : len;
  size_t padded = (sz + align - 1) & ~(align - 1);
  void *p = aligned_alloc(align, padded);
  if (p) {
    memset(p, 0, padded);
    atomic_fetch_add(&tr->allocs, 1);
    atomic_fetch_add(&tr->live_bytes, len);
  }
  return p;
}

static bool tracked_resize(void *ctx, void *memory, size_t memory_len, uint8_t alignment, size_t new_len, uintptr_t ret_addr) {
  (void)ctx; (void)memory; (void)memory_len; (void)alignment; (void)new_len; (void)ret_addr;
  return false;
}

static void *tracked_remap(void *ctx, void *memory, size_t memory_len, uint8_t alignment, size_t new_len, uintptr_t ret_addr) {
  (void)ctx; (void)memory; (void)memory_len; (void)alignment; (void)new_len; (void)ret_addr;
  return NULL;
}

static void tracked_free(void *ctx, void *memory, size_t memory_len, uint8_t alignment, uintptr_t ret_addr) {
  (void)alignment; (void)ret_addr;
  if (!memory) return;
  AllocTracker *tr = (AllocTracker *)ctx;
  atomic_fetch_add(&tr->frees, 1);
  atomic_fetch_sub(&tr->live_bytes, memory_len);
  free(memory);
}

static const WittyAllocatorVtable g_tracked_vtable = {
  .alloc = tracked_alloc,
  .resize = tracked_resize,
  .remap = tracked_remap,
  .free = tracked_free,
};

typedef struct {
  uint32_t (*abi_version)(void);
  const char *(*version_string)(void);
  WittyResult (*sgr_new)(const WittyAllocator *, WittySgrParser *);
  void (*sgr_free)(WittySgrParser);
  WittyResult (*sgr_set_params)(WittySgrParser, const uint16_t *, const char *, size_t);
  bool (*sgr_next)(WittySgrParser, WittySgrAttribute *);
  WittySgrAttributeTag (*sgr_attribute_tag)(WittySgrAttribute);
  WittyResult (*key_event_new)(const WittyAllocator *, WittyKeyEvent *);
  void (*key_event_free)(WittyKeyEvent);
  void (*key_event_set_action)(WittyKeyEvent, WittyKeyAction);
  void (*key_event_set_key)(WittyKeyEvent, WittyKey);
  WittyResult (*key_encoder_new)(const WittyAllocator *, WittyKeyEncoder *);
  void (*key_encoder_free)(WittyKeyEncoder);
  WittyResult (*key_encoder_encode)(WittyKeyEncoder, WittyKeyEvent, char *, size_t, size_t *);
  WittyResult (*osc_new)(const WittyAllocator *, WittyOscParser *);
  void (*osc_free)(WittyOscParser);
  void (*osc_next)(WittyOscParser, uint8_t);
  WittyOscCommand (*osc_end)(WittyOscParser, uint8_t);
  WittyOscCommandType (*osc_command_type)(WittyOscCommand);
  bool (*osc_command_data)(WittyOscCommand, WittyOscCommandData, void *);
  bool (*paste_is_safe)(const char *, size_t);
  WittyResult (*terminal_new)(const WittyAllocator *, const WittyTerminalOptions *, WittyTerminal *);
  void (*terminal_free)(WittyTerminal);
  void (*terminal_reset)(WittyTerminal);
  WittyResult (*terminal_feed)(WittyTerminal, const uint8_t *, size_t);
  WittyResult (*terminal_write_until)(WittyTerminal, const uint8_t *, size_t, uint32_t, WittyWriteResult *);
  WittyResult (*memory_usage)(WittyTerminal, WittyMemoryUsage *);
  void (*terminal_set_reply_callback)(WittyTerminal, WittyTerminalReplyFn, void *);
  size_t (*terminal_reply_pending)(WittyTerminal);
  WittyResult (*terminal_drain_replies)(WittyTerminal, uint8_t *, size_t, size_t *);
  WittyResult (*terminal_dirty_rows)(WittyTerminal, bool *, size_t);
  void (*terminal_clear_dirty)(WittyTerminal);
  WittyResult (*terminal_resize)(WittyTerminal, uint16_t, uint16_t);
  void (*terminal_get_size)(WittyTerminal, uint16_t *, uint16_t *);
  WittyScreen (*terminal_active_screen)(WittyTerminal);
  WittyResult (*terminal_get_cursor)(WittyTerminal, WittyTerminalCursor *);
  const char *(*terminal_get_title)(WittyTerminal, size_t *);
  const char *(*terminal_title)(WittyTerminal, size_t *);
  const char *(*terminal_get_cwd)(WittyTerminal, size_t *);
  const char *(*terminal_cwd)(WittyTerminal, size_t *);
  bool (*terminal_get_mode)(WittyTerminal, uint16_t, bool, bool *);
  WittyResult (*terminal_get_modes)(WittyTerminal, WittyTerminalModes *);
  WittyResult (*terminal_modes)(WittyTerminal, WittyTerminalModes *);
  size_t (*terminal_scrollback_rows)(WittyTerminal);
  size_t (*terminal_scrollback)(WittyTerminal);
  size_t (*terminal_total_rows)(WittyTerminal);
  WittyResult (*terminal_scroll_viewport)(WittyTerminal, int32_t);
  WittyResult (*terminal_scroll_to_top)(WittyTerminal);
  WittyResult (*terminal_scroll_to_bottom)(WittyTerminal);
  WittyResult (*terminal_scrollback_line)(WittyTerminal, size_t, WittyCell *, size_t, size_t *);
  WittyResult (*terminal_scrollback_text)(WittyTerminal, size_t, char *, size_t, size_t *);
  void (*terminal_set_key_encoder_opts)(WittyTerminal, WittyKeyEncoder);
  uint64_t (*terminal_bell_count)(WittyTerminal);
  WittyResult (*render_state_new)(const WittyAllocator *, WittyRenderState *);
  void (*render_state_free)(WittyRenderState);
  WittyResult (*render_state_update)(WittyRenderState, WittyTerminal);
  WittyResult (*render_state_get_info)(WittyRenderState, WittyRenderInfo *);
  WittyResult (*render_state_get_dirty_rows)(WittyRenderState, bool *, size_t);
  bool (*render_state_next_dirty_row)(WittyRenderState, size_t *, uint16_t *, WittyRenderRowInfo *);
  void (*render_state_clear_dirty)(WittyRenderState);
  WittyResult (*render_state_get_row)(WittyRenderState, uint16_t, WittyRenderRowInfo *);
  WittyResult (*render_state_get_row_cells)(WittyRenderState, uint16_t, WittyCell *, size_t, size_t *);
  WittyResult (*render_state_get_cell_grapheme)(WittyRenderState, uint16_t, uint16_t, uint32_t *, size_t, size_t *);
  WittyResult (*render_state_get_palette)(WittyRenderState, WittyColorRgb *);
  WittyResult (*terminal_snapshot)(WittyTerminal, WittyRenderState, WittyRenderInfo *);
  WittyResult (*formatter_new)(const WittyAllocator *, WittyTerminal, const WittyFormatterOptions *, WittyFormatter *);
  void (*formatter_free)(WittyFormatter);
  WittyResult (*formatter_format_buf)(WittyFormatter, char *, size_t, size_t *);
  WittyResult (*formatter_format_alloc)(WittyFormatter, const WittyAllocator *, char **, size_t *);
  void (*string_free)(const WittyAllocator *, char *, size_t);
  WittyResult (*terminal_snapshot_stream)(WittyTerminal, const WittySnapshotOptions *, WittySnapshotWriteFn, void *);
  WittyResult (*terminal_snapshot_alloc)(WittyTerminal, const WittySnapshotOptions *, const WittyAllocator *, uint8_t **, size_t *);
  void (*snapshot_free)(const WittyAllocator *, uint8_t *, size_t);
} VtApi;

#define LOAD_SYM(api, lib, field, sym) \
  do { \
    void *p_ = dlsym((lib), (sym)); \
    if (!p_) { \
      fprintf(stderr, "Missing symbol %s: %s\n", (sym), dlerror()); \
      exit(2); \
    } \
    memcpy(&(api)->field, &p_, sizeof(p_)); \
  } while (0)

static void load_api(void *lib, VtApi *api) {
  LOAD_SYM(api, lib, abi_version, "witty_vt_abi_version");
  LOAD_SYM(api, lib, version_string, "witty_vt_version_string");
  LOAD_SYM(api, lib, sgr_new, "ghostty_sgr_new");
  LOAD_SYM(api, lib, sgr_free, "ghostty_sgr_free");
  LOAD_SYM(api, lib, sgr_set_params, "ghostty_sgr_set_params");
  LOAD_SYM(api, lib, sgr_next, "ghostty_sgr_next");
  LOAD_SYM(api, lib, sgr_attribute_tag, "ghostty_sgr_attribute_tag");
  LOAD_SYM(api, lib, key_event_new, "witty_key_event_new");
  LOAD_SYM(api, lib, key_event_free, "witty_key_event_free");
  LOAD_SYM(api, lib, key_event_set_action, "witty_key_event_set_action");
  LOAD_SYM(api, lib, key_event_set_key, "witty_key_event_set_key");
  LOAD_SYM(api, lib, key_encoder_new, "witty_key_encoder_new");
  LOAD_SYM(api, lib, key_encoder_free, "witty_key_encoder_free");
  LOAD_SYM(api, lib, key_encoder_encode, "witty_key_encoder_encode");
  LOAD_SYM(api, lib, osc_new, "witty_osc_new");
  LOAD_SYM(api, lib, osc_free, "witty_osc_free");
  LOAD_SYM(api, lib, osc_next, "witty_osc_next");
  LOAD_SYM(api, lib, osc_end, "witty_osc_end");
  LOAD_SYM(api, lib, osc_command_type, "witty_osc_command_type");
  LOAD_SYM(api, lib, osc_command_data, "witty_osc_command_data");
  LOAD_SYM(api, lib, paste_is_safe, "witty_paste_is_safe");
  LOAD_SYM(api, lib, terminal_new, "witty_vt_terminal_new");
  LOAD_SYM(api, lib, terminal_free, "witty_vt_terminal_free");
  LOAD_SYM(api, lib, terminal_reset, "witty_vt_terminal_reset");
  LOAD_SYM(api, lib, terminal_feed, "witty_vt_terminal_feed");
  LOAD_SYM(api, lib, terminal_write_until, "witty_vt_terminal_write_until");
  LOAD_SYM(api, lib, memory_usage, "witty_vt_memory_usage");
  LOAD_SYM(api, lib, terminal_set_reply_callback, "witty_vt_terminal_set_reply_callback");
  LOAD_SYM(api, lib, terminal_reply_pending, "witty_vt_terminal_reply_pending");
  LOAD_SYM(api, lib, terminal_drain_replies, "witty_vt_terminal_drain_replies");
  LOAD_SYM(api, lib, terminal_dirty_rows, "witty_vt_terminal_dirty_rows");
  LOAD_SYM(api, lib, terminal_clear_dirty, "witty_vt_terminal_clear_dirty");
  LOAD_SYM(api, lib, terminal_resize, "witty_vt_terminal_resize");
  LOAD_SYM(api, lib, terminal_get_size, "witty_vt_terminal_get_size");
  LOAD_SYM(api, lib, terminal_active_screen, "witty_vt_terminal_active_screen");
  LOAD_SYM(api, lib, terminal_get_cursor, "witty_vt_terminal_get_cursor");
  LOAD_SYM(api, lib, terminal_get_title, "witty_vt_terminal_get_title");
  LOAD_SYM(api, lib, terminal_title, "witty_vt_terminal_title");
  LOAD_SYM(api, lib, terminal_get_cwd, "witty_vt_terminal_get_cwd");
  LOAD_SYM(api, lib, terminal_cwd, "witty_vt_terminal_cwd");
  LOAD_SYM(api, lib, terminal_get_mode, "witty_vt_terminal_get_mode");
  LOAD_SYM(api, lib, terminal_get_modes, "witty_vt_terminal_get_modes");
  LOAD_SYM(api, lib, terminal_modes, "witty_vt_terminal_modes");
  LOAD_SYM(api, lib, terminal_scrollback_rows, "witty_vt_terminal_scrollback_rows");
  LOAD_SYM(api, lib, terminal_scrollback, "witty_vt_terminal_scrollback");
  LOAD_SYM(api, lib, terminal_total_rows, "witty_vt_terminal_total_rows");
  LOAD_SYM(api, lib, terminal_scroll_viewport, "witty_vt_terminal_scroll_viewport");
  LOAD_SYM(api, lib, terminal_scroll_to_top, "witty_vt_terminal_scroll_to_top");
  LOAD_SYM(api, lib, terminal_scroll_to_bottom, "witty_vt_terminal_scroll_to_bottom");
  LOAD_SYM(api, lib, terminal_scrollback_line, "witty_vt_terminal_scrollback_line");
  LOAD_SYM(api, lib, terminal_scrollback_text, "witty_vt_terminal_scrollback_text");
  LOAD_SYM(api, lib, terminal_set_key_encoder_opts, "witty_vt_terminal_set_key_encoder_opts");
  LOAD_SYM(api, lib, terminal_bell_count, "witty_vt_terminal_bell_count");
  LOAD_SYM(api, lib, render_state_new, "witty_vt_render_state_new");
  LOAD_SYM(api, lib, render_state_free, "witty_vt_render_state_free");
  LOAD_SYM(api, lib, render_state_update, "witty_vt_render_state_update");
  LOAD_SYM(api, lib, render_state_get_info, "witty_vt_render_state_get_info");
  LOAD_SYM(api, lib, render_state_get_dirty_rows, "witty_vt_render_state_get_dirty_rows");
  LOAD_SYM(api, lib, render_state_next_dirty_row, "witty_vt_render_state_next_dirty_row");
  LOAD_SYM(api, lib, render_state_clear_dirty, "witty_vt_render_state_clear_dirty");
  LOAD_SYM(api, lib, render_state_get_row, "witty_vt_render_state_get_row");
  LOAD_SYM(api, lib, render_state_get_row_cells, "witty_vt_render_state_get_row_cells");
  LOAD_SYM(api, lib, render_state_get_cell_grapheme, "witty_vt_render_state_get_cell_grapheme");
  LOAD_SYM(api, lib, render_state_get_palette, "witty_vt_render_state_get_palette");
  LOAD_SYM(api, lib, terminal_snapshot, "witty_vt_terminal_snapshot");
  LOAD_SYM(api, lib, formatter_new, "witty_vt_formatter_new");
  LOAD_SYM(api, lib, formatter_free, "witty_vt_formatter_free");
  LOAD_SYM(api, lib, formatter_format_buf, "witty_vt_formatter_format_buf");
  LOAD_SYM(api, lib, formatter_format_alloc, "witty_vt_formatter_format_alloc");
  LOAD_SYM(api, lib, string_free, "witty_vt_string_free");
  LOAD_SYM(api, lib, terminal_snapshot_stream, "witty_vt_terminal_snapshot_stream");
  LOAD_SYM(api, lib, terminal_snapshot_alloc, "witty_vt_terminal_snapshot_alloc");
  LOAD_SYM(api, lib, snapshot_free, "witty_vt_snapshot_free");
}

static void test_null_guards(void *lib, const VtApi *api) {
  WittyResult (*ghostty_ke_new)(const WittyAllocator *, WittyKeyEvent *) = NULL;
  void (*ghostty_ke_free)(WittyKeyEvent) = NULL;
  void (*ghostty_ke_set_action)(WittyKeyEvent, WittyKeyAction) = NULL;
  WittyKeyAction (*ghostty_ke_get_action)(WittyKeyEvent) = NULL;
  void (*ghostty_ke_set_key)(WittyKeyEvent, WittyKey) = NULL;
  WittyKey (*ghostty_ke_get_key)(WittyKeyEvent) = NULL;
  void (*ghostty_ke_set_mods)(WittyKeyEvent, WittyMods) = NULL;
  WittyMods (*ghostty_ke_get_mods)(WittyKeyEvent) = NULL;
  void (*ghostty_ke_set_cmods)(WittyKeyEvent, WittyMods) = NULL;
  WittyMods (*ghostty_ke_get_cmods)(WittyKeyEvent) = NULL;
  void (*ghostty_ke_set_comp)(WittyKeyEvent, bool) = NULL;
  bool (*ghostty_ke_get_comp)(WittyKeyEvent) = NULL;
  void (*ghostty_ke_set_utf8)(WittyKeyEvent, const char *, size_t) = NULL;
  const char *(*ghostty_ke_get_utf8)(WittyKeyEvent, size_t *) = NULL;
  void (*ghostty_ke_set_cp)(WittyKeyEvent, uint32_t) = NULL;
  uint32_t (*ghostty_ke_get_cp)(WittyKeyEvent) = NULL;
  void (*ghostty_osc_reset_fn)(WittyOscParser) = NULL;
  void (*ghostty_osc_next_fn)(WittyOscParser, uint8_t) = NULL;
  WittyOscCommand (*ghostty_osc_end_fn)(WittyOscParser, uint8_t) = NULL;
  void (*ghostty_sgr_reset_fn)(WittySgrParser) = NULL;
  void (*ghostty_rgb_get_fn)(WittyColorRgb, uint8_t *, uint8_t *, uint8_t *) = NULL;

  struct { void **dst; const char *sym; } extra[] = {
    { (void **)&ghostty_ke_new, "ghostty_key_event_new" },
    { (void **)&ghostty_ke_free, "ghostty_key_event_free" },
    { (void **)&ghostty_ke_set_action, "ghostty_key_event_set_action" },
    { (void **)&ghostty_ke_get_action, "ghostty_key_event_get_action" },
    { (void **)&ghostty_ke_set_key, "ghostty_key_event_set_key" },
    { (void **)&ghostty_ke_get_key, "ghostty_key_event_get_key" },
    { (void **)&ghostty_ke_set_mods, "ghostty_key_event_set_mods" },
    { (void **)&ghostty_ke_get_mods, "ghostty_key_event_get_mods" },
    { (void **)&ghostty_ke_set_cmods, "ghostty_key_event_set_consumed_mods" },
    { (void **)&ghostty_ke_get_cmods, "ghostty_key_event_get_consumed_mods" },
    { (void **)&ghostty_ke_set_comp, "ghostty_key_event_set_composing" },
    { (void **)&ghostty_ke_get_comp, "ghostty_key_event_get_composing" },
    { (void **)&ghostty_ke_set_utf8, "ghostty_key_event_set_utf8" },
    { (void **)&ghostty_ke_get_utf8, "ghostty_key_event_get_utf8" },
    { (void **)&ghostty_ke_set_cp, "ghostty_key_event_set_unshifted_codepoint" },
    { (void **)&ghostty_ke_get_cp, "ghostty_key_event_get_unshifted_codepoint" },
    { (void **)&ghostty_osc_reset_fn, "ghostty_osc_reset" },
    { (void **)&ghostty_osc_next_fn, "ghostty_osc_next" },
    { (void **)&ghostty_osc_end_fn, "ghostty_osc_end" },
    { (void **)&ghostty_sgr_reset_fn, "ghostty_sgr_reset" },
    { (void **)&ghostty_rgb_get_fn, "ghostty_color_rgb_get" },
  };
  for (size_t i = 0; i < sizeof(extra) / sizeof(extra[0]); i++) {
    void *p = dlsym(lib, extra[i].sym);
    assert(p != NULL);
    *extra[i].dst = p;
  }

  assert(ghostty_ke_new(NULL, NULL) == WITTY_INVALID_VALUE);
  ghostty_ke_free(NULL);
  ghostty_ke_set_action(NULL, WITTY_KEY_ACTION_PRESS);
  assert(ghostty_ke_get_action(NULL) == WITTY_KEY_ACTION_RELEASE);
  ghostty_ke_set_key(NULL, GHOSTTY_KEY_A);
  assert(ghostty_ke_get_key(NULL) == GHOSTTY_KEY_UNIDENTIFIED);
  ghostty_ke_set_mods(NULL, WITTY_MODS_CTRL);
  assert(ghostty_ke_get_mods(NULL) == 0);
  ghostty_ke_set_cmods(NULL, WITTY_MODS_SHIFT);
  assert(ghostty_ke_get_cmods(NULL) == 0);
  ghostty_ke_set_comp(NULL, true);
  assert(!ghostty_ke_get_comp(NULL));
  ghostty_ke_set_utf8(NULL, "x", 1);
  size_t utf8_len = 99;
  assert(ghostty_ke_get_utf8(NULL, &utf8_len) == NULL && utf8_len == 0);
  ghostty_ke_set_cp(NULL, 97);
  assert(ghostty_ke_get_cp(NULL) == 0);

  ghostty_osc_reset_fn(NULL);
  ghostty_osc_next_fn(NULL, '0');
  assert(ghostty_osc_end_fn(NULL, 7) == NULL);
  assert(api->osc_command_type(NULL) == WITTY_OSC_COMMAND_INVALID);
  assert(!api->osc_command_data(NULL, WITTY_OSC_DATA_CHANGE_WINDOW_TITLE_STR, NULL));

  ghostty_sgr_reset_fn(NULL);
  assert(api->sgr_new(NULL, NULL) == WITTY_INVALID_VALUE);
  api->sgr_free(NULL);

  uint8_t r = 0, b = 0;
  WittyColorRgb rgb = { .r = 11, .g = 22, .b = 33 };
  ghostty_rgb_get_fn(rgb, &r, NULL, &b);
  assert(r == 11 && b == 33);
  ghostty_rgb_get_fn(rgb, NULL, NULL, NULL);

  WittyWriteResult wres = WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(NULL, (const uint8_t *)"a", 1, WITTY_WRITE_BOUNDARY_NONE, &wres) == WITTY_INVALID_VALUE);
  WittyMemoryUsage mem = WITTY_INIT_SIZED(WittyMemoryUsage);
  assert(api->memory_usage(NULL, &mem) == WITTY_INVALID_VALUE);
  size_t cursor = 0;
  assert(!api->render_state_next_dirty_row(NULL, &cursor, NULL, NULL));
  assert(api->terminal_snapshot_stream(NULL, NULL, NULL, NULL) == WITTY_INVALID_VALUE);
  assert(api->terminal_snapshot_alloc(NULL, NULL, NULL, NULL, NULL) == WITTY_INVALID_VALUE);
  api->snapshot_free(NULL, NULL, 0);
}

static void test_sgr_tags(const VtApi *api, const WittyAllocator *alloc) {
  WittySgrParser parser = NULL;
  assert(api->sgr_new(alloc, &parser) == WITTY_SUCCESS);

  uint16_t red_fg[] = {31};
  assert(api->sgr_set_params(parser, red_fg, NULL, 1) == WITTY_SUCCESS);
  GhosttySgrAttribute attr;
  assert(api->sgr_next(parser, &attr));
  assert(attr.tag == GHOSTTY_SGR_ATTR_FG_8);
  assert(api->sgr_attribute_tag(attr) == 25);
  assert(attr.value.fg_8 == GHOSTTY_COLOR_NAMED_RED);
  assert(!api->sgr_next(parser, &attr));

  uint16_t kakoune[] = {4, 3, 38, 2, 51, 51, 51, 48, 2, 170, 170, 170, 58, 2, 255, 97, 136};
  char seps[] = ":;;;;;;;;;;;;;;;";
  assert(api->sgr_set_params(parser, kakoune, seps, 17) == WITTY_SUCCESS);

  assert(api->sgr_next(parser, &attr));
  assert(attr.tag == GHOSTTY_SGR_ATTR_UNDERLINE);
  assert(attr.value.underline == GHOSTTY_SGR_UNDERLINE_CURLY);

  assert(api->sgr_next(parser, &attr));
  assert(attr.tag == GHOSTTY_SGR_ATTR_DIRECT_COLOR_FG);
  assert(attr.value.direct_color_fg.r == 51 && attr.value.direct_color_fg.g == 51 && attr.value.direct_color_fg.b == 51);

  assert(api->sgr_next(parser, &attr));
  assert(attr.tag == GHOSTTY_SGR_ATTR_DIRECT_COLOR_BG);
  assert(attr.value.direct_color_bg.r == 170 && attr.value.direct_color_bg.g == 170 && attr.value.direct_color_bg.b == 170);

  assert(api->sgr_next(parser, &attr));
  assert(attr.tag == GHOSTTY_SGR_ATTR_UNDERLINE_COLOR);
  assert(attr.value.underline_color.r == 255 && attr.value.underline_color.g == 97 && attr.value.underline_color.b == 136);

  assert(!api->sgr_next(parser, &attr));
  api->sgr_free(parser);
}

static void test_terminal_size_limits(const VtApi *api, const WittyAllocator *alloc) {
  static const struct {
    uint16_t cols;
    uint16_t rows;
  } invalid_sizes[] = {
    { 10000, 10000 },
    { 4097, 1 },
    { 1, 4097 },
    { 2000, 2000 },
    { 0, 24 },
    { 80, 0 },
  };

  for (size_t i = 0; i < sizeof(invalid_sizes) / sizeof(invalid_sizes[0]); i++) {
    WittyTerminalOptions opts = {
      .cols = invalid_sizes[i].cols,
      .rows = invalid_sizes[i].rows,
    };
    WittyTerminal bad = (WittyTerminal)(uintptr_t)0x1;
    assert(api->terminal_new(alloc, &opts, &bad) == WITTY_INVALID_VALUE);
    assert(bad == NULL);
  }

  // NULL opts with default allocator/options also validates cleanly and caps resize.
  WittyTerminal term = NULL;
  WittyTerminalOptions init_opts = { .cols = 80, .rows = 24 };
  assert(api->terminal_new(alloc, &init_opts, &term) == WITTY_SUCCESS);
  assert(term != NULL);

  for (size_t i = 0; i < sizeof(invalid_sizes) / sizeof(invalid_sizes[0]); i++) {
    assert(api->terminal_resize(term, invalid_sizes[i].cols, invalid_sizes[i].rows) == WITTY_INVALID_VALUE);
    uint16_t cols = 0, rows = 0;
    api->terminal_get_size(term, &cols, &rows);
    assert(cols == 80 && rows == 24);
  }

  // Valid large boundary sizes within caps (<= 4096 cols/rows, <= 1,000,000 cells).
  assert(api->terminal_resize(term, 4096, 200) == WITTY_SUCCESS);
  uint16_t cols = 0, rows = 0;
  api->terminal_get_size(term, &cols, &rows);
  assert(cols == 4096 && rows == 200);

  assert(api->terminal_resize(term, 200, 4096) == WITTY_SUCCESS);
  api->terminal_get_size(term, &cols, &rows);
  assert(cols == 200 && rows == 4096);
  api->terminal_free(term);

  // Verify terminal_new succeeds directly at valid boundary sizes too.
  WittyTerminalOptions wide_opts = { .cols = 4096, .rows = 200 };
  WittyTerminal wide_term = NULL;
  assert(api->terminal_new(alloc, &wide_opts, &wide_term) == WITTY_SUCCESS);
  api->terminal_get_size(wide_term, &cols, &rows);
  assert(cols == 4096 && rows == 200);
  api->terminal_free(wide_term);

  WittyTerminalOptions tall_opts = { .cols = 200, .rows = 4096 };
  WittyTerminal tall_term = NULL;
  assert(api->terminal_new(alloc, &tall_opts, &tall_term) == WITTY_SUCCESS);
  api->terminal_get_size(tall_term, &cols, &rows);
  assert(cols == 200 && rows == 4096);
  api->terminal_free(tall_term);
}

static void run_terminal_exercise(const VtApi *api, const WittyAllocator *alloc, int thread_id) {
  WittyTerminalOptions opts = {
    .cols = 24,
    .rows = 5,
    .flags = WITTY_TERMINAL_OPT_HAS_FG_RGB | WITTY_TERMINAL_OPT_HAS_BG_RGB,
    .max_scrollback_bytes = 512 * 1024,
    .max_scrollback_lines = 1000,
    .fg_rgb = {.r = 240, .g = 240, .b = 240},
    .bg_rgb = {.r = 16, .g = 18, .b = 24},
  };
  WittyTerminal term = NULL;
  assert(api->terminal_new(alloc, &opts, &term) == WITTY_SUCCESS);

  char feed_buf[512];
  int flen = snprintf(
    feed_buf,
    sizeof(feed_buf),
    "\x1b]0;Title-%d\x07\x1b]7;file://host/t%d\x07\a"
    "\x1b[?2004h\x1b[?1h"
    "\x1b[1;31mRow0\x1b[0m\r\nRow1 \xE4\xB8\xAD\r\nRow2\r\nRow3\r\nRow4\r\nRow5\r\nRow6",
    thread_id, thread_id
  );
  assert(flen > 0);
  assert(api->terminal_feed(term, (const uint8_t *)feed_buf, (size_t)flen) == WITTY_SUCCESS);

  size_t title_len = 0;
  const char *title = api->terminal_get_title(term, &title_len);
  char expected_title[32];
  snprintf(expected_title, sizeof(expected_title), "Title-%d", thread_id);
  assert(title != NULL && title_len == strlen(expected_title));
  assert(strcmp(title, expected_title) == 0);

  size_t cwd_len = 0;
  const char *cwd = api->terminal_get_cwd(term, &cwd_len);
  char expected_cwd[32];
  snprintf(expected_cwd, sizeof(expected_cwd), "file://host/t%d", thread_id);
  assert(cwd != NULL && cwd_len == strlen(expected_cwd));
  assert(strcmp(cwd, expected_cwd) == 0);

  assert(api->terminal_bell_count(term) == 1);

  WittyTerminalModes modes;
  assert(api->terminal_get_modes(term, &modes) == WITTY_SUCCESS);
  assert(modes.bracketed_paste);
  assert(modes.cursor_keys);
  assert(!modes.alt_screen);

  bool dec_2004 = false;
  assert(api->terminal_get_mode(term, 2004, false, &dec_2004) && dec_2004);

  assert(api->terminal_scrollback_rows(term) >= 2);
  assert(api->terminal_total_rows(term) >= 7);

  char sb_text[128];
  size_t sb_len = 0;
  assert(api->terminal_scrollback_text(term, 0, sb_text, sizeof(sb_text), &sb_len) == WITTY_SUCCESS);
  assert(sb_len == 4 && memcmp(sb_text, "Row0", 4) == 0);

  WittyCell sb_cells[24];
  size_t sb_cell_len = 0;
  assert(api->terminal_scrollback_line(term, 0, sb_cells, 24, &sb_cell_len) == WITTY_SUCCESS);
  assert(sb_cell_len == 24);
  assert(sb_cells[0].codepoint == 'R');
  assert((sb_cells[0].style_flags & WITTY_CELL_FLAG_BOLD) != 0);
  assert(sb_cells[0].fg_kind == WITTY_COLOR_KIND_PALETTE && sb_cells[0].fg_palette == 1);

  WittyRenderState rs = NULL;
  assert(api->render_state_new(alloc, &rs) == WITTY_SUCCESS);
  WittyRenderInfo info;
  assert(api->terminal_snapshot(term, rs, &info) == WITTY_SUCCESS);
  assert(info.cols == 24 && info.rows == 5);
  assert(info.dirty == WITTY_RENDER_DIRTY_FULL);
  assert(info.screen == WITTY_SCREEN_PRIMARY);

  bool dirty_flags[5] = {false};
  assert(api->render_state_get_dirty_rows(rs, dirty_flags, 5) == WITTY_SUCCESS);
  for (int i = 0; i < 5; i++) assert(dirty_flags[i]);
  api->render_state_clear_dirty(rs);

  assert(api->render_state_get_info(rs, &info) == WITTY_SUCCESS);
  assert(info.dirty == WITTY_RENDER_DIRTY_NONE);

  const char *patch = "\x1b[2;1HZ";
  assert(api->terminal_feed(term, (const uint8_t *)patch, strlen(patch)) == WITTY_SUCCESS);
  assert(api->render_state_update(rs, term) == WITTY_SUCCESS);
  assert(api->render_state_get_info(rs, &info) == WITTY_SUCCESS);
  assert(info.dirty == WITTY_RENDER_DIRTY_PARTIAL);
  assert(info.has_dirty_rows && info.dirty_row_min == 1 && info.dirty_row_max == 4);
  assert(api->render_state_get_dirty_rows(rs, dirty_flags, 5) == WITTY_SUCCESS);
  assert(!dirty_flags[0] && dirty_flags[1] && !dirty_flags[2] && !dirty_flags[3] && dirty_flags[4]);

  size_t dirty_cursor = 0;
  uint16_t dirty_y = 0;
  WittyRenderRowInfo dirty_row_info = {0};
  uint16_t seen_dirty[5] = {0};
  size_t seen_count = 0;
  while (api->render_state_next_dirty_row(rs, &dirty_cursor, &dirty_y, &dirty_row_info)) {
    assert(seen_count < 5);
    assert(dirty_row_info.dirty && dirty_row_info.cell_count == 24);
    seen_dirty[seen_count++] = dirty_y;
  }
  assert(seen_count == 2 && seen_dirty[0] == 1 && seen_dirty[1] == 4);
  assert(!api->render_state_next_dirty_row(rs, &dirty_cursor, &dirty_y, NULL));

  api->render_state_clear_dirty(rs);
  const char *same_row = "Q";
  assert(api->terminal_feed(term, (const uint8_t *)same_row, 1) == WITTY_SUCCESS);
  assert(api->render_state_update(rs, term) == WITTY_SUCCESS);
  assert(api->render_state_get_info(rs, &info) == WITTY_SUCCESS);
  assert(info.dirty == WITTY_RENDER_DIRTY_PARTIAL);
  assert(info.has_dirty_rows && info.dirty_row_min == 1 && info.dirty_row_max == 1);

  WittyCell vp_cells[24];
  size_t vp_count = 0;
  assert(api->render_state_get_row_cells(rs, 1, vp_cells, 24, &vp_count) == WITTY_SUCCESS);
  assert(vp_count == 24 && vp_cells[0].codepoint == 'Z');

  assert(api->terminal_scroll_to_top(term) == WITTY_SUCCESS);
  assert(api->terminal_scroll_to_bottom(term) == WITTY_SUCCESS);

  assert(api->terminal_resize(term, 12, 6) == WITTY_SUCCESS);
  uint16_t cols = 0, rows = 0;
  api->terminal_get_size(term, &cols, &rows);
  assert(cols == 12 && rows == 6);

  // Key encoder synced with cursor_keys mode -> ArrowUp produces "\x1bOA"
  WittyKeyEncoder enc = NULL;
  WittyKeyEvent ev = NULL;
  assert(api->key_encoder_new(alloc, &enc) == WITTY_SUCCESS);
  assert(api->key_event_new(alloc, &ev) == WITTY_SUCCESS);
  api->terminal_set_key_encoder_opts(term, enc);
  api->key_event_set_action(ev, WITTY_KEY_ACTION_PRESS);
  api->key_event_set_key(ev, GHOSTTY_KEY_ARROW_UP);
  char kbuf[16];
  size_t kwritten = 0;
  assert(api->key_encoder_encode(enc, ev, kbuf, sizeof(kbuf), &kwritten) == WITTY_SUCCESS);
  assert(kwritten == 3 && memcmp(kbuf, "\x1bOA", 3) == 0);
  api->key_event_free(ev);
  api->key_encoder_free(enc);

  // Formatter plain + alloc
  WittyFormatter fmt = NULL;
  WittyFormatterOptions fopts = {
    .format = WITTY_FORMAT_PLAIN,
    .unwrap = false,
    .trim = true,
  };
  assert(api->formatter_new(alloc, term, &fopts, &fmt) == WITTY_SUCCESS);
  char *out_str = NULL;
  size_t out_len = 0;
  assert(api->formatter_format_alloc(fmt, alloc, &out_str, &out_len) == WITTY_SUCCESS);
  assert(out_str != NULL && out_len > 0 && strstr(out_str, "Row6") != NULL);
  api->string_free(alloc, out_str, out_len);
  api->formatter_free(fmt);

  api->render_state_free(rs);
  api->terminal_free(term);
}

typedef struct {
  uint8_t *buf;
  size_t len;
  size_t cap;
} SnapStreamBuf;

static bool snap_stream_collect(void *ctx, const uint8_t *data, size_t len) {
  SnapStreamBuf *s = (SnapStreamBuf *)ctx;
  if (s->len + len > s->cap) {
    size_t ncap = s->cap == 0 ? 4096 : s->cap * 2;
    while (ncap < s->len + len) ncap *= 2;
    uint8_t *nbuf = (uint8_t *)realloc(s->buf, ncap);
    if (!nbuf) return false;
    s->buf = nbuf;
    s->cap = ncap;
  }
  if (len > 0) memcpy(s->buf + s->len, data, len);
  s->len += len;
  return true;
}

static uint32_t read_u32_le(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static uint16_t read_u16_le(const uint8_t *p) {
  return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static uint64_t read_u64_le(const uint8_t *p) {
  return (uint64_t)read_u32_le(p) | ((uint64_t)read_u32_le(p + 4) << 32);
}

static uint32_t fnv1a_32_bytes(const uint8_t *p, size_t len) {
  uint32_t h = 0x811c9dc5u;
  for (size_t i = 0; i < len; i++) {
    h ^= p[i];
    h *= 0x01000193u;
  }
  return h;
}

static void test_write_until_memory_and_snapshot(const VtApi *api, const WittyAllocator *alloc) {
  WittyTerminalOptions opts = {
    .cols = 16,
    .rows = 4,
    .flags = WITTY_TERMINAL_OPT_HAS_FG_RGB | WITTY_TERMINAL_OPT_HAS_BG_RGB,
    .max_scrollback_bytes = 512 * 1024,
  };
  WittyTerminal term = NULL;
  assert(api->terminal_new(alloc, &opts, &term) == WITTY_SUCCESS);

  // Initial memory usage invariants (no alternate screen yet).
  WittyMemoryUsage m0 = WITTY_INIT_SIZED(WittyMemoryUsage);
  assert(api->memory_usage(term, &m0) == WITTY_SUCCESS);
  assert(m0.size == sizeof(WittyMemoryUsage));
  assert(m0.primary_bytes > 0);
  assert(m0.primary_bytes == m0.primary_grid_bytes + m0.primary_scrollback_bytes);
  assert(m0.alternate_bytes == 0);
  assert(m0.total_bytes == m0.primary_bytes + m0.alternate_bytes + m0.placement_bytes);
  assert(m0.page_count >= 1);

  // Event-stopped VT write_until tests: OSC_END, BEL, LF, GROUND.
  const char *stream = "\x1b]0;BoundaryTitle\x07\aLineA\n\x1b[31mRed";
  size_t stream_len = strlen(stream);
  size_t off = 0;
  WittyWriteResult wr = WITTY_INIT_SIZED(WittyWriteResult);

  assert(api->terminal_write_until(term, (const uint8_t *)(stream + off), stream_len - off,
                                   WITTY_WRITE_BOUNDARY_OSC_START, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_OSC_START && wr.bytes_consumed == 2);
  off += wr.bytes_consumed;

  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)(stream + off), stream_len - off,
                                   WITTY_WRITE_BOUNDARY_OSC_END, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && (wr.boundary & WITTY_WRITE_BOUNDARY_OSC_END) != 0);
  off += wr.bytes_consumed;

  size_t tlen = 0;
  const char *title = api->terminal_get_title(term, &tlen);
  assert(title != NULL && tlen == 13 && memcmp(title, "BoundaryTitle", 13) == 0);

  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)(stream + off), stream_len - off,
                                   WITTY_WRITE_BOUNDARY_BEL, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_BEL && wr.bytes_consumed == 1);
  assert(api->terminal_bell_count(term) == 1);
  off += wr.bytes_consumed;

  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)(stream + off), stream_len - off,
                                   WITTY_WRITE_BOUNDARY_LF, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_LF && wr.bytes_consumed == 6);
  off += wr.bytes_consumed;

  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)(stream + off), stream_len - off,
                                   WITTY_WRITE_BOUNDARY_GROUND, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_GROUND && wr.bytes_consumed == 5);
  off += wr.bytes_consumed;

  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)(stream + off), stream_len - off,
                                   WITTY_WRITE_BOUNDARY_NONE, &wr) == WITTY_SUCCESS);
  assert(!wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_NONE && wr.bytes_consumed == 3);

  // Also test APC start/end boundaries cleanly.
  const char *apc_stream = "\x1b_Ga=q;\x1b\\OK";
  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)apc_stream, strlen(apc_stream),
                                   WITTY_WRITE_BOUNDARY_APC_START, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_APC_START && wr.bytes_consumed == 2);
  size_t apc_off = wr.bytes_consumed;
  wr = (WittyWriteResult)WITTY_INIT_SIZED(WittyWriteResult);
  assert(api->terminal_write_until(term, (const uint8_t *)(apc_stream + apc_off),
                                   strlen(apc_stream) - apc_off,
                                   WITTY_WRITE_BOUNDARY_GROUND, &wr) == WITTY_SUCCESS);
  assert(wr.stopped && wr.boundary == WITTY_WRITE_BOUNDARY_GROUND);
  apc_off += wr.bytes_consumed;
  assert(strcmp(apc_stream + apc_off, "OK") == 0);

  // Generate scrollback lines and enter alternate screen to test memory accounting.
  for (int i = 0; i < 8; i++) {
    char row[32];
    int n = snprintf(row, sizeof(row), "\r\nHistLine-%d", i);
    assert(api->terminal_feed(term, (const uint8_t *)row, (size_t)n) == WITTY_SUCCESS);
  }
  const char *alt_seq = "\x1b[?1049hAltText";
  assert(api->terminal_feed(term, (const uint8_t *)alt_seq, strlen(alt_seq)) == WITTY_SUCCESS);

  WittyMemoryUsage m1 = WITTY_INIT_SIZED(WittyMemoryUsage);
  assert(api->memory_usage(term, &m1) == WITTY_SUCCESS);
  assert(m1.scrollback_rows > 0);
  assert(m1.alternate_bytes > 0);
  assert(m1.primary_bytes == m1.primary_grid_bytes + m1.primary_scrollback_bytes);
  assert(m1.primary_cold_bytes <= m1.primary_scrollback_bytes);
  assert(m1.total_bytes == m1.primary_bytes + m1.alternate_bytes + m1.placement_bytes);

  // Binary snapshot stream + alloc must produce identical deterministic bytes.
  WittySnapshotOptions sopts = {
    .size = sizeof(WittySnapshotOptions),
    .flags = WITTY_SNAPSHOT_FLAG_INCLUDE_SCROLLBACK | WITTY_SNAPSHOT_FLAG_INCLUDE_PALETTE,
    .max_scrollback_rows = 4,
  };
  SnapStreamBuf sbuf = {0};
  assert(api->terminal_snapshot_stream(term, &sopts, snap_stream_collect, &sbuf) == WITTY_SUCCESS);

  uint8_t *abuf = NULL;
  size_t alen = 0;
  assert(api->terminal_snapshot_alloc(term, &sopts, alloc, &abuf, &alen) == WITTY_SUCCESS);
  assert(abuf != NULL && alen == sbuf.len && alen >= 12);
  assert(memcmp(abuf, sbuf.buf, alen) == 0);

  // Parse header + chunks and verify FNV-1a checksum.
  assert(read_u32_le(abuf) == WITTY_SNAPSHOT_MAGIC);
  assert(read_u16_le(abuf + 4) == WITTY_SNAPSHOT_FORMAT_VERSION);
  assert(read_u32_le(abuf + 8) == WITTY_VT_ABI_VERSION);

  size_t pos = 12;
  bool saw_header = false, saw_palette = false, saw_end = false;
  uint64_t row_chunks = 0;
  size_t end_chunk_start = 0;
  uint64_t end_rows = 0;
  uint32_t end_hash = 0;
  while (pos < alen) {
    uint8_t kind = abuf[pos];
    uint32_t plen = read_u32_le(abuf + pos + 1);
    const uint8_t *payload = abuf + pos + 5;
    if (kind == WITTY_SNAPSHOT_CHUNK_HEADER) {
      assert(read_u16_le(payload) == 16 && read_u16_le(payload + 2) == 4);
      assert(payload[4] == WITTY_SCREEN_ALTERNATE);
      saw_header = true;
    } else if (kind == WITTY_SNAPSHOT_CHUNK_PALETTE) {
      assert(plen == 256 * 3);
      saw_palette = true;
    } else if (kind == WITTY_SNAPSHOT_CHUNK_ROW) {
      uint32_t cells = read_u32_le(payload + 8);
      assert(cells == 16);
      assert(plen == 12 + cells * 24);
      row_chunks++;
    } else if (kind == WITTY_SNAPSHOT_CHUNK_END) {
      assert(plen == 12);
      end_chunk_start = pos;
      end_rows = read_u64_le(payload);
      end_hash = read_u32_le(payload + 8);
      saw_end = true;
    }
    pos += 5 + plen;
  }
  assert(pos == alen);
  assert(saw_header && saw_palette && saw_end);
  assert(row_chunks == 4 && end_rows == row_chunks); // alternate screen has 0 scrollback + 4 viewport rows
  assert(fnv1a_32_bytes(abuf, end_chunk_start) == end_hash);

  api->snapshot_free(alloc, abuf, alen);
  free(sbuf.buf);
  api->terminal_free(term);
}

typedef struct {
  char buf[256];
  size_t len;
} ReplyCapture;

static void capture_reply_cb(void *ctx, const uint8_t *data, size_t len) {
  ReplyCapture *cap = (ReplyCapture *)ctx;
  size_t copy = len;
  if (cap->len + copy >= sizeof(cap->buf)) {
    copy = sizeof(cap->buf) - 1 - cap->len;
  }
  if (copy > 0) {
    memcpy(cap->buf + cap->len, data, copy);
    cap->len += copy;
    cap->buf[cap->len] = '\0';
  }
}

static void test_replies_dirty_rows_and_aliases(const VtApi *api, const WittyAllocator *alloc) {
  WittyTerminalOptions opts = {
    .cols = 20,
    .rows = 4,
    .max_scrollback_bytes = 256 * 1024,
  };
  WittyTerminal term = NULL;
  assert(api->terminal_new(alloc, &opts, &term) == WITTY_SUCCESS);

  // Aliases title / cwd / modes / scrollback
  const char *meta = "\x1b]0;AliasTitle\x07\x1b]7;file://h/p\x07\x1b[?2004hL0\r\nL1\r\nL2\r\nL3\r\nL4";
  assert(api->terminal_feed(term, (const uint8_t *)meta, strlen(meta)) == WITTY_SUCCESS);

  size_t tlen = 0, clen = 0;
  assert(strcmp(api->terminal_title(term, &tlen), "AliasTitle") == 0 && tlen == 10);
  assert(strcmp(api->terminal_cwd(term, &clen), "file://h/p") == 0 && clen == 10);
  WittyTerminalModes m = {0};
  assert(api->terminal_modes(term, &m) == WITTY_SUCCESS && m.bracketed_paste);
  assert(api->terminal_scrollback(term) == api->terminal_scrollback_rows(term));
  assert(api->terminal_scrollback(term) >= 1);

  // Direct terminal dirty_rows + clear_dirty
  bool dflags[4] = {false};
  assert(api->terminal_dirty_rows(term, dflags, 4) == WITTY_SUCCESS);
  assert(dflags[0] && dflags[3]);
  api->terminal_clear_dirty(term);
  assert(api->terminal_dirty_rows(term, dflags, 4) == WITTY_SUCCESS);
  for (int i = 0; i < 4; i++) assert(!dflags[i]);

  assert(api->terminal_feed(term, (const uint8_t *)"\x1b[2;1HX", 7) == WITTY_SUCCESS);
  assert(api->terminal_dirty_rows(term, dflags, 4) == WITTY_SUCCESS);
  assert(!dflags[0] && dflags[1] && !dflags[2] && dflags[3]);

  // Buffered reply drain: DA1, DSR CPR, DECRPM, XTVERSION, Kitty query
  const char *queries = "\x1b[c\x1b[6n\x1b[?2004$p\x1b[>0q\x1b[?u";
  assert(api->terminal_feed(term, (const uint8_t *)queries, strlen(queries)) == WITTY_SUCCESS);
  size_t pending = api->terminal_reply_pending(term);
  assert(pending > 0);
  size_t probe_len = 0;
  assert(api->terminal_drain_replies(term, NULL, 0, &probe_len) == WITTY_OUT_OF_MEMORY);
  assert(probe_len == pending);
  char rbuf[256];
  size_t drained = 0;
  assert(api->terminal_drain_replies(term, (uint8_t *)rbuf, sizeof(rbuf) - 1, &drained) == WITTY_SUCCESS);
  assert(drained == pending);
  rbuf[drained] = '\0';
  assert(strstr(rbuf, "\x1b[?62;22c") != NULL);
  assert(strstr(rbuf, "\x1b[2;2R") != NULL);
  assert(strstr(rbuf, "\x1b[?2004;1$y") != NULL);
  assert(strstr(rbuf, "\x1bP>|witty 0.1.0\x1b\\") != NULL);
  assert(strstr(rbuf, "\x1b[?0u") != NULL);
  assert(api->terminal_reply_pending(term) == 0);

  // Callback reply delivery
  ReplyCapture cap = {0};
  api->terminal_set_reply_callback(term, capture_reply_cb, &cap);
  assert(api->terminal_feed(term, (const uint8_t *)"\x1b[5n", 4) == WITTY_SUCCESS);
  assert(cap.len == 4 && strcmp(cap.buf, "\x1b[0n") == 0);
  assert(api->terminal_reply_pending(term) == 0);

  api->terminal_free(term);
}

typedef struct {
  const VtApi *api;
  const WittyAllocator *alloc;
  int thread_id;
} WorkerArgs;

static void *thread_worker(void *arg) {
  WorkerArgs *wa = (WorkerArgs *)arg;
  for (int i = 0; i < 10; i++) {
    test_sgr_tags(wa->api, wa->alloc);
    run_terminal_exercise(wa->api, wa->alloc, wa->thread_id);
  }
  return NULL;
}

int main(int argc, char **argv) {
  const char *lib_path = argc > 1 ? argv[1] : "./v-out/lib/libwitty-vt.so";
  void *lib = dlopen(lib_path, RTLD_NOW | RTLD_LOCAL);
  if (!lib) {
    fprintf(stderr, "dlopen(%s) failed: %s\n", lib_path, dlerror());
    return 1;
  }

  VtApi api = {0};
  load_api(lib, &api);

  assert(api.abi_version() == WITTY_VT_ABI_VERSION);
  assert(strcmp(api.version_string(), "0.1.0") == 0);
  assert(api.paste_is_safe("echo ok", 7));
  assert(!api.paste_is_safe("echo\nbad", 8));

  test_null_guards(lib, &api);

  AllocTracker tracker = {0};
  WittyAllocator alloc = {
    .ctx = &tracker,
    .vtable = &g_tracked_vtable,
  };

  test_sgr_tags(&api, &alloc);
  test_terminal_size_limits(&api, &alloc);
  test_write_until_memory_and_snapshot(&api, &alloc);
  test_replies_dirty_rows_and_aliases(&api, &alloc);
  run_terminal_exercise(&api, &alloc, 0);

  pthread_t threads[4];
  WorkerArgs args[4];
  for (int i = 0; i < 4; i++) {
    args[i].api = &api;
    args[i].alloc = &alloc;
    args[i].thread_id = i + 1;
    assert(pthread_create(&threads[i], NULL, thread_worker, &args[i]) == 0);
  }
  for (int i = 0; i < 4; i++) {
    assert(pthread_join(threads[i], NULL) == 0);
  }

  size_t allocs = atomic_load(&tracker.allocs);
  size_t frees = atomic_load(&tracker.frees);
  size_t live = atomic_load(&tracker.live_bytes);
  printf("c_abi_regression_test: abi=0x%08x ver=%s allocs=%zu frees=%zu live_bytes=%zu\n",
         api.abi_version(), api.version_string(), allocs, frees, live);
  assert(allocs > 0 && allocs == frees);
  assert(live == 0);

  dlclose(lib);
  printf("c_abi_regression_test: ALL CHECKS PASSED\n");
  return 0;
}
