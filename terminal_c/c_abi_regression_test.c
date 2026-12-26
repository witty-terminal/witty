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
#include <witty/vt.h>

_Static_assert(WITTY_VT_ABI_VERSION == 0x00010000u, "ABI version mismatch");
_Static_assert(sizeof(GhosttyResult) == 4, "GhosttyResult size");
_Static_assert(GHOSTTY_SGR_ATTR_UNSET == 0, "SGR UNSET");
_Static_assert(GHOSTTY_SGR_ATTR_UNDERLINE == 7, "SGR UNDERLINE");
_Static_assert(GHOSTTY_SGR_ATTR_RESET_UNDERLINE == 8, "SGR RESET_UNDERLINE");
_Static_assert(GHOSTTY_SGR_ATTR_UNDERLINE_COLOR == 9, "SGR UNDERLINE_COLOR");
_Static_assert(GHOSTTY_SGR_ATTR_DIRECT_COLOR_FG == 22, "SGR DIRECT_COLOR_FG");
_Static_assert(GHOSTTY_SGR_ATTR_DIRECT_COLOR_BG == 23, "SGR DIRECT_COLOR_BG");
_Static_assert(GHOSTTY_SGR_ATTR_BG_8 == 24, "SGR BG_8");
_Static_assert(GHOSTTY_SGR_ATTR_FG_8 == 25, "SGR FG_8 must be 25");
_Static_assert(WITTY_SGR_ATTR_FG_8 == 25, "WITTY SGR FG_8 must be 25");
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
  WittyResult (*terminal_resize)(WittyTerminal, uint16_t, uint16_t);
  void (*terminal_get_size)(WittyTerminal, uint16_t *, uint16_t *);
  WittyScreen (*terminal_active_screen)(WittyTerminal);
  WittyResult (*terminal_get_cursor)(WittyTerminal, WittyTerminalCursor *);
  const char *(*terminal_get_title)(WittyTerminal, size_t *);
  const char *(*terminal_get_cwd)(WittyTerminal, size_t *);
  bool (*terminal_get_mode)(WittyTerminal, uint16_t, bool, bool *);
  WittyResult (*terminal_get_modes)(WittyTerminal, WittyTerminalModes *);
  size_t (*terminal_scrollback_rows)(WittyTerminal);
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
  LOAD_SYM(api, lib, terminal_resize, "witty_vt_terminal_resize");
  LOAD_SYM(api, lib, terminal_get_size, "witty_vt_terminal_get_size");
  LOAD_SYM(api, lib, terminal_active_screen, "witty_vt_terminal_active_screen");
  LOAD_SYM(api, lib, terminal_get_cursor, "witty_vt_terminal_get_cursor");
  LOAD_SYM(api, lib, terminal_get_title, "witty_vt_terminal_get_title");
  LOAD_SYM(api, lib, terminal_get_cwd, "witty_vt_terminal_get_cwd");
  LOAD_SYM(api, lib, terminal_get_mode, "witty_vt_terminal_get_mode");
  LOAD_SYM(api, lib, terminal_get_modes, "witty_vt_terminal_get_modes");
  LOAD_SYM(api, lib, terminal_scrollback_rows, "witty_vt_terminal_scrollback_rows");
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
