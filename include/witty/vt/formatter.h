/**
 * @file formatter.h
 *
 * Terminal screen/state formatter (plain text, VT replay, HTML) C ABI.
 */

#ifndef WITTY_VT_FORMATTER_H
#define WITTY_VT_FORMATTER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <witty/vt/allocator.h>
#include <witty/vt/result.h>
#include <witty/vt/terminal.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct WittyFormatter* WittyFormatter;

typedef enum {
  WITTY_FORMAT_PLAIN = 0,
  WITTY_FORMAT_VT = 1,
  WITTY_FORMAT_HTML = 2,
} WittyFormatKind;

typedef struct {
  WittyFormatKind format;
  bool unwrap;
  bool trim;
  bool emit_palette;
  bool emit_modes;
  bool emit_scrolling_region;
  bool emit_tabstops;
  bool emit_pwd;
  bool emit_keyboard;
  bool emit_cursor;
  bool emit_style;
  bool emit_hyperlink;
  uint8_t reserved;
} WittyFormatterOptions;

GhosttyResult witty_vt_formatter_new(const GhosttyAllocator* allocator,
                                     WittyTerminal term,
                                     const WittyFormatterOptions* opts,
                                     WittyFormatter* out);

void witty_vt_formatter_free(WittyFormatter fmt);

/**
 * Format into a caller-supplied buffer.
 * Returns GHOSTTY_OUT_OF_MEMORY and writes the required byte length to
 * *out_len if out_buf is NULL or out_buf_size is too small.
 */
GhosttyResult witty_vt_formatter_format_buf(WittyFormatter fmt,
                                            char* out_buf,
                                            size_t out_buf_size,
                                            size_t* out_len);

/**
 * Format into an allocator-allocated null-terminated buffer.
 * Caller must free the returned buffer with witty_vt_string_free(allocator, ptr, len).
 */
GhosttyResult witty_vt_formatter_format_alloc(WittyFormatter fmt,
                                              const GhosttyAllocator* allocator,
                                              char** out_buf,
                                              size_t* out_len);

void witty_vt_string_free(const GhosttyAllocator* allocator,
                          char* ptr,
                          size_t len);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_FORMATTER_H */
