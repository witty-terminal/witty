# `libwitty-vt` C ABI Guide

`libwitty-vt` exposes Witty's virtual terminal engine, incremental render state, formatter, key
encoder, OSC parser, SGR parser, and paste safety utilities behind a self-contained C ABI.

## Headers and Compatibility Aliases

Include the umbrella header `<witty/vt.h>`:

- Primary symbols and types use the `witty_vt_*`, `witty_*`, `Witty*`, and `WITTY_*` prefixes
  (guarded by `WITTY_VT_H`).
- Legacy Ghostty compatibility symbols and types (`ghostty_*`, `Ghostty*`, `GHOSTTY_*`,
  `GHOSTTY_VT_H`) are exported alongside the primary symbols so existing consumers build and link
  without changes.

## ABI Versioning

Call `witty_vt_abi_version()` (and compare against `WITTY_VT_ABI_VERSION` at compile time) and
`witty_vt_version_string()` to verify header/library compatibility after `dlopen`:

- `WITTY_VT_ABI_VERSION` packs `(major << 16) | (minor << 8) | patch`.
- Minor increments are backward-compatible additive exports; major increments indicate breaking
  layout or signature changes.

## Memory Ownership

1. **Custom Allocator (`WittyAllocator` / `GhosttyAllocator`):**
   Every constructor (`witty_vt_terminal_new`, `witty_vt_render_state_new`,
   `witty_vt_formatter_new`, `witty_key_event_new`, `witty_key_encoder_new`, `witty_osc_new`,
   `witty_sgr_new`) accepts an optional `const WittyAllocator *`. Passing `NULL` selects the
   default aligned libc `malloc`/`free` allocator.
2. **Opaque Handles:**
   Every handle returned by `*_new` must be released by its matching `*_free` function. Passing
   `NULL` to any `*_free` function is a safe no-op.
3. **Borrowed Pointers:**
   - `witty_vt_terminal_get_title()` and `witty_vt_terminal_get_cwd()` return NUL-terminated
     pointers owned by the `WittyTerminal` handle; they remain valid until the next call to
     `witty_vt_terminal_feed()`, `witty_vt_terminal_reset()`, or `witty_vt_terminal_free()`.
   - `witty_osc_command_data()` returns a pointer valid until the next call on the same
     `WittyOscParser`.
   - `witty_key_event_set_utf8()` borrows the caller buffer; the caller must keep it alive while the
     `WittyKeyEvent` uses it.
4. **Caller-Owned Buffers and Allocated Strings:**
   - `witty_vt_formatter_format_buf()`, `witty_vt_terminal_scrollback_text()`,
     `witty_vt_terminal_scrollback_line()`, `witty_vt_render_state_get_row_cells()`,
     `witty_vt_render_state_get_cell_grapheme()`, and `witty_key_encoder_encode()` write directly
     into caller-provided buffers (returning `WITTY_OUT_OF_MEMORY` with `*out_len` set to the
     required count when the buffer is `NULL` or too small).
   - `witty_vt_formatter_format_alloc()` returns a NUL-terminated buffer released with
     `witty_vt_string_free(allocator, ptr, len)`. `witty_vt_terminal_snapshot_alloc()` returns a
     binary snapshot buffer released with `witty_vt_snapshot_free(allocator, ptr, len)`.
     `witty_vt_terminal_snapshot_stream()` streams the same deterministic binary framing directly
     to a caller sink callback with bounded scratch memory.

## Thread Safety and Runtime Design

- **Per-handle confinement:** Independent `WittyTerminal`, `WittyRenderState`, `WittyFormatter`,
  `WittyKeyEvent`, `WittyKeyEncoder`, `WittyOscParser`, and `WittySgrParser` instances share no
  mutable state and can be used concurrently from separate OS threads. Concurrent access to the
  same handle requires external synchronization by the caller.
- **External OS threads and GC safety:** All C-ABI wrapper allocations use explicit manual
  cleanup (`lib_allocator` / `@[manualfree]` design matching `-gc none` and WASM builds). On
  native shared library builds that link V's collector, C-ABI entry points automatically register
  calling host threads on first entry and unregister them on thread exit so `dlopen` consumers in
  C, Rust, and Node-API worker pools never fault on unregistered threads.

## Symbol Visibility and Self-Contained Linkage

- **Strict ELF/Mach-O symbol isolation:** `libwitty-vt.so` is linked with `-Wl,--version-script`
  and `-Wl,--exclude-libs,ALL` (and `-Wl,-exported_symbols_list` on macOS) so ONLY the documented
  `witty_vt_*`, `witty_*`, and `ghostty_*` public C ABI symbols are exported. Internal V runtime,
  Boehm GC, Unicode, `simdutf`, and Highway symbols are hidden (`local: *;`), preventing symbol
  collisions inside C, Rust, Zig, and Node-API hosts.
- **Self-contained linkage:** `libwitty-vt.so` resolves all internal V runtime/TLS helpers and
  links cleanly with `-Wl,--no-undefined` and `dlopen(..., RTLD_NOW | RTLD_LOCAL)`.
