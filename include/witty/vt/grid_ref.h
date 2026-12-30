/**
 * @file grid_ref.h
 *
 * Tracked grid reference C ABI for pins that survive scrollback eviction.
 */

#ifndef WITTY_VT_GRID_REF_H
#define WITTY_VT_GRID_REF_H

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

typedef struct WittyGridRefImpl* WittyGridRef;

typedef struct {
  size_t size;
  uint32_t row;
  uint16_t col;
  bool valid;
  uint8_t reserved;
} WittyGridCoord;

WittyResult witty_vt_grid_ref_track(WittyTerminal term,
                                    uint32_t row,
                                    uint16_t col,
                                    WittyGridRef* out);

WittyResult witty_vt_grid_ref_resolve(WittyGridRef ref,
                                      WittyGridCoord* out);

void witty_vt_grid_ref_untrack(WittyGridRef ref);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_GRID_REF_H */
