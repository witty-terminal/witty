/**
 * @file selection.h
 *
 * Word, line, block, and prompt-output selection gesture C ABI.
 */

#ifndef WITTY_VT_SELECTION_H
#define WITTY_VT_SELECTION_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <witty/vt/result.h>
#include <witty/vt/terminal.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef WITTY_INIT_SIZED
#define WITTY_INIT_SIZED(T) { .size = sizeof(T) }
#endif

typedef enum {
  WITTY_SELECTION_NONE = 0,
  WITTY_SELECTION_CHAR = 1,
  WITTY_SELECTION_WORD = 2,
  WITTY_SELECTION_LINE = 3,
  WITTY_SELECTION_BLOCK = 4,
  WITTY_SELECTION_PROMPT_OUTPUT = 5,
} WittySelectionMode;

typedef struct {
  size_t size;
  uint32_t start_row;
  uint32_t end_row;
  uint16_t start_col;
  uint16_t end_col;
  WittySelectionMode mode;
  bool active;
  uint8_t reserved[3];
} WittySelectionRange;

WittyResult witty_vt_selection_set(WittyTerminal term,
                                   const WittySelectionRange* range);

WittyResult witty_vt_selection_get(WittyTerminal term,
                                   WittySelectionRange* out);

void witty_vt_selection_clear(WittyTerminal term);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_SELECTION_H */
