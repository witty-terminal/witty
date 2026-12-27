/**
 * @file snapshot.h
 *
 * Deterministic, versioned binary snapshot streaming C ABI for libwitty-vt.
 */

#ifndef WITTY_VT_SNAPSHOT_H
#define WITTY_VT_SNAPSHOT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <witty/vt/allocator.h>
#include <witty/vt/result.h>
#include <witty/vt/terminal.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Magic value "WVTS" (little-endian 0x53545657). */
#define WITTY_SNAPSHOT_MAGIC 0x53545657u
#define WITTY_SNAPSHOT_FORMAT_VERSION 1u

#define WITTY_SNAPSHOT_FLAG_INCLUDE_SCROLLBACK (1u << 0)
#define WITTY_SNAPSHOT_FLAG_INCLUDE_PALETTE (1u << 1)

typedef enum {
  WITTY_SNAPSHOT_CHUNK_HEADER = 1,
  WITTY_SNAPSHOT_CHUNK_PALETTE = 2,
  WITTY_SNAPSHOT_CHUNK_ROW = 3,
  WITTY_SNAPSHOT_CHUNK_END = 255,
} WittySnapshotChunkKind;

typedef enum {
  WITTY_SNAPSHOT_ROW_SCROLLBACK = 0,
  WITTY_SNAPSHOT_ROW_VIEWPORT = 1,
} WittySnapshotRowKind;

typedef struct {
  size_t size;
  uint32_t flags;
  uint32_t max_scrollback_rows;
} WittySnapshotOptions;

/**
 * Streaming sink callback invoked by witty_vt_terminal_snapshot_stream().
 * Return true to continue streaming or false to abort (returns WITTY_OUT_OF_MEMORY).
 */
typedef bool (*WittySnapshotWriteFn)(void* ctx, const uint8_t* data, size_t len);

/**
 * Stream a deterministic little-endian binary snapshot of `term` to `write_fn`.
 *
 * Binary framing:
 * - Stream header (12 bytes): magic u32 (0x53545657), format_version u16 (1),
 *   reserved u16 (0), abi_version u32.
 * - Chunk sequence: [kind u8, payload_len u32 LE, payload...]
 *   - HEADER (1): cols u16, rows u16, active_screen u8, cursor_visible u8,
 *     cursor_style u8, reserved u8, cursor_x u16, cursor_y u16, modes_mask u32,
 *     scrollback_rows u64, title_len u32, cwd_len u32, title bytes, cwd bytes.
 *   - PALETTE (2, when INCLUDE_PALETTE set): 256 * RGB (768 bytes).
 *   - ROW (3): row_kind u8, row_flags u8 (bit0=wrap, bit1=wrap_cont),
 *     reserved u16, row_index u32, cell_count u32, cell_count * 24-byte cell record.
 *   - END (255): emitted_rows u64, fnv1a_32 u32 (FNV-1a over prior emitted bytes).
 */
GhosttyResult witty_vt_terminal_snapshot_stream(WittyTerminal term,
                                                const WittySnapshotOptions* opts,
                                                WittySnapshotWriteFn write_fn,
                                                void* ctx);

/**
 * Materialize a binary snapshot into an allocator-owned buffer.
 * Caller must release `*out_buf` with witty_vt_snapshot_free(allocator, *out_buf, *out_len).
 */
GhosttyResult witty_vt_terminal_snapshot_alloc(WittyTerminal term,
                                               const WittySnapshotOptions* opts,
                                               const GhosttyAllocator* allocator,
                                               uint8_t** out_buf,
                                               size_t* out_len);

void witty_vt_snapshot_free(const GhosttyAllocator* allocator,
                            uint8_t* ptr,
                            size_t len);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_SNAPSHOT_H */
