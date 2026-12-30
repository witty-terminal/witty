/**
 * @file kitty_graphics.h
 *
 * Kitty/Sixel image metadata and placement iterator C ABI.
 */

#ifndef WITTY_VT_KITTY_GRAPHICS_H
#define WITTY_VT_KITTY_GRAPHICS_H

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

typedef struct {
  size_t size;
  uint32_t image_id;
  uint32_t width;
  uint32_t height;
  uint64_t transmit_time;
  uint64_t pixel_revision;
  bool anonymous;
  uint8_t reserved[7];
} WittyImageInfo;

typedef struct {
  size_t size;
  uint32_t image_id;
  int32_t x;
  int32_t y;
  int32_t z;
  uint32_t width;
  uint32_t height;
  uint32_t source_x;
  uint32_t source_y;
  uint32_t source_width;
  uint32_t source_height;
} WittyImagePlacement;

size_t witty_vt_kitty_image_count(WittyTerminal term);

WittyResult witty_vt_kitty_image_get(WittyTerminal term,
                                     uint32_t image_id,
                                     WittyImageInfo* out);

bool witty_vt_kitty_next_placement(WittyTerminal term,
                                   size_t* cursor,
                                   WittyImagePlacement* out);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_KITTY_GRAPHICS_H */
