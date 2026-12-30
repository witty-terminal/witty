/**
 * @file search.h
 *
 * Incremental scrollback search C ABI for libwitty-vt.
 */

#ifndef WITTY_VT_SEARCH_H
#define WITTY_VT_SEARCH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <witty/vt/allocator.h>
#include <witty/vt/result.h>
#include <witty/vt/terminal.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef WITTY_INIT_SIZED
#define WITTY_INIT_SIZED(T) { .size = sizeof(T) }
#endif

typedef struct WittySearchImpl* WittySearch;

typedef struct {
  size_t size;
  bool case_sensitive;
  bool use_regex;
  bool wrap;
  uint8_t reserved[5];
} WittySearchOptions;

typedef struct {
  size_t size;
  uint32_t row;
  uint16_t start_col;
  uint16_t end_col;
  bool valid;
  uint8_t reserved[7];
} WittySearchMatch;

WittyResult witty_vt_search_new(const GhosttyAllocator* allocator,
                                WittyTerminal term,
                                WittySearch* out);

void witty_vt_search_free(WittySearch search);

WittyResult witty_vt_search_set_query(WittySearch search,
                                      const char* needle,
                                      size_t needle_len,
                                      const WittySearchOptions* opts);

size_t witty_vt_search_match_count(WittySearch search);

bool witty_vt_search_get_match(WittySearch search,
                               size_t index,
                               WittySearchMatch* out);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_SEARCH_H */
