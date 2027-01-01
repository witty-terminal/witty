#!/usr/bin/env node
'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

async function main() {
  const loaderPath = path.resolve(
    process.argv[2] || path.join(__dirname, '..', 'v-out', 'bin', 'witty-vt.js')
  );
  if (!fs.existsSync(loaderPath)) {
    throw new Error(`WASM loader not found: ${loaderPath}`);
  }

  const logs = [];
  const mod = await require(loaderPath)({
    ghosttyLog: (text) => logs.push(text),
  });

  const wasmPath = loaderPath.replace(/\.js$/, '.wasm');
  const wasmBytes = fs.readFileSync(wasmPath);
  const exports = WebAssembly.Module.exports(new WebAssembly.Module(wasmBytes));
  assert.ok(exports.some((e) => e.name === 'witty_vt_abi_version'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_terminal_new'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_terminal_write_until'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_memory_usage'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_render_state_next_dirty_row'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_terminal_snapshot_stream'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_terminal_snapshot_alloc'));
  assert.ok(exports.some((e) => e.name === 'witty_vt_snapshot_free'));

  assert.equal(mod._witty_vt_abi_version(), (1 << 16) | (0 << 8) | 0);
  const verPtr = mod._witty_vt_version_string();
  const verEnd = mod.HEAPU8.indexOf(0, verPtr);
  assert.equal(
    new TextDecoder().decode(mod.HEAPU8.subarray(verPtr, verEnd)),
    '0.1.0'
  );

  const ptr = mod._ghostty_wasm_alloc_opaque();
  const size = mod._ghostty_wasm_alloc_usize();
  const u8Ptr = mod._ghostty_wasm_alloc_u8();
  const u16Arr = mod._ghostty_wasm_alloc_u16_array(17);
  const attr = mod._ghostty_wasm_alloc_sgr_attribute();
  const buf = mod._ghostty_wasm_alloc_u8_array(512);

  // SGR C-ABI tag parity: fg_8 == 25, direct_color_fg == 22, direct_color_bg == 23
  assert.equal(mod._ghostty_sgr_new(0, ptr), 0);
  const sgr = mod.HEAPU32[ptr >>> 2];
  mod.HEAPU16.set(
    [4, 3, 38, 2, 51, 51, 51, 48, 2, 170, 170, 170, 58, 2, 255, 97, 136],
    u16Arr >>> 1
  );
  mod.HEAPU8.set(Buffer.from(':;;;;;;;;;;;;;;;'), buf);
  assert.equal(mod._ghostty_sgr_set_params(sgr, u16Arr, buf, 17), 0);
  const attrs = [];
  while (mod._ghostty_sgr_next(sgr, attr)) {
    const tag = mod._ghostty_sgr_attribute_tag(attr);
    const data = mod._ghostty_sgr_attribute_value(attr);
    attrs.push([
      tag,
      tag === 7
        ? mod.HEAPU32[data >>> 2]
        : Array.from(mod.HEAPU8.subarray(data, data + 3)),
    ]);
  }
  assert.deepEqual(attrs, [
    [7, 3],
    [22, [51, 51, 51]],
    [23, [170, 170, 170]],
    [9, [255, 97, 136]],
  ]);

  mod.HEAPU16[u16Arr >>> 1] = 31;
  assert.equal(mod._ghostty_sgr_set_params(sgr, u16Arr, 0, 1), 0);
  assert.equal(mod._ghostty_sgr_next(sgr, attr), 1);
  assert.equal(mod._ghostty_sgr_attribute_tag(attr), 25);
  assert.equal(mod.HEAPU8[mod._ghostty_sgr_attribute_value(attr)], 1);
  mod._ghostty_sgr_free(sgr);

  // Key encoder & event
  assert.equal(mod._witty_key_encoder_new(0, ptr), 0);
  const encoder = mod.HEAPU32[ptr >>> 2];
  assert.equal(mod._witty_key_event_new(0, ptr), 0);
  const event = mod.HEAPU32[ptr >>> 2];
  mod.HEAPU8[u8Ptr] = 0x1f;
  mod._witty_key_encoder_setopt(encoder, 5, u8Ptr);
  mod._witty_key_event_set_action(event, 0);
  mod._witty_key_event_set_key(event, 56);
  mod._witty_key_event_set_mods(event, 2);
  assert.equal(mod._witty_key_encoder_encode(encoder, event, buf, 512, size), 0);
  const encodedLen = mod.HEAPU32[size >>> 2];
  assert.equal(
    new TextDecoder().decode(mod.HEAPU8.subarray(buf, buf + encodedLen)),
    '\x1b[57442;5:3u'
  );
  mod._witty_key_event_free(event);
  mod._witty_key_encoder_free(encoder);

  // Terminal engine feed/title/cwd/scrollback/resize/render-state
  assert.equal(mod._witty_vt_terminal_new(0, 0, ptr), 0);
  const term = mod.HEAPU32[ptr >>> 2];
  const feed = Buffer.from(
    '\x1b]0;WasmTitle\x07\x1b]7;file://wasm/app\x07Hello\r\nWorld'
  );
  mod.HEAPU8.set(feed, buf);
  assert.equal(mod._witty_vt_terminal_feed(term, buf, feed.length), 0);

  const titlePtr = mod._witty_vt_terminal_get_title(term, size);
  assert.equal(
    new TextDecoder().decode(
      mod.HEAPU8.subarray(titlePtr, titlePtr + mod.HEAPU32[size >>> 2])
    ),
    'WasmTitle'
  );
  const cwdPtr = mod._witty_vt_terminal_get_cwd(term, size);
  assert.equal(
    new TextDecoder().decode(
      mod.HEAPU8.subarray(cwdPtr, cwdPtr + mod.HEAPU32[size >>> 2])
    ),
    'file://wasm/app'
  );
  assert.equal(mod._witty_vt_terminal_scrollback_text(term, 0, buf, 512, size), 0);
  assert.equal(
    new TextDecoder().decode(mod.HEAPU8.subarray(buf, buf + mod.HEAPU32[size >>> 2])),
    'Hello'
  );
  assert.equal(mod._witty_vt_terminal_resize(term, 40, 10), 0);

  assert.equal(mod._witty_vt_render_state_new(0, ptr), 0);
  const rs = mod.HEAPU32[ptr >>> 2];
  assert.equal(mod._witty_vt_render_state_update(rs, term), 0);
  mod._witty_vt_render_state_clear_dirty(rs);
  mod._witty_vt_render_state_free(rs);

  assert.equal(mod._witty_vt_formatter_new(0, term, 0, ptr), 0);
  const fmt = mod.HEAPU32[ptr >>> 2];
  assert.equal(mod._witty_vt_formatter_format_buf(fmt, buf, 512, size), 0);
  const formatted = new TextDecoder().decode(
    mod.HEAPU8.subarray(buf, buf + mod.HEAPU32[size >>> 2])
  );
  assert.ok(formatted.includes('Hello'));
  assert.ok(formatted.includes('World'));
  mod._witty_vt_formatter_free(fmt);

  mod._witty_vt_terminal_free(term);

  mod._ghostty_wasm_free_u8_array(buf, 512);
  mod._ghostty_wasm_free_sgr_attribute(attr);
  mod._ghostty_wasm_free_u16_array(u16Arr, 17);
  mod._ghostty_wasm_free_u8(u8Ptr);
  mod._ghostty_wasm_free_usize(size);
  mod._ghostty_wasm_free_opaque(ptr);

  console.log('lib_vt_wasm_test.js: all WASM C-ABI checks passed');
}

main().catch((err) => {
  console.error(err);
  process.exitCode = 1;
});
