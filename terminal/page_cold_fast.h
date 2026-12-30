#ifndef WITTY_TERMINAL_PAGE_COLD_FAST_H
#define WITTY_TERMINAL_PAGE_COLD_FAST_H

#include "page_storage.h"
#include <stdint.h>
#include <string.h>

#define WITTY_COLD_LZ_HASH_BITS 13U
#define WITTY_COLD_LZ_HASH_SIZE (1U << WITTY_COLD_LZ_HASH_BITS)

static inline uint16_t witty_cold_read_u16(const uint8_t *p) {
    uint16_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint32_t witty_cold_read_u32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline uint64_t witty_cold_read_u64(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline void witty_cold_write_u16(uint8_t *p, uint16_t v) {
    memcpy(p, &v, sizeof(v));
}

static inline void witty_cold_write_u32(uint8_t *p, uint32_t v) {
    memcpy(p, &v, sizeof(v));
}

static inline void witty_cold_write_u64(uint8_t *p, uint64_t v) {
    memcpy(p, &v, sizeof(v));
}

static inline uint16_t witty_cold_pack_row_flags(const WittyPageRow *h) {
    uint16_t v = 0;
    if (h->wrap) v |= (uint16_t)(1U << 0);
    if (h->wrap_continuation) v |= (uint16_t)(1U << 1);
    if (h->grapheme) v |= (uint16_t)(1U << 2);
    if (h->styled) v |= (uint16_t)(1U << 3);
    if (h->hyperlink) v |= (uint16_t)(1U << 4);
    v |= (uint16_t)((h->semantic_prompt & 0x3U) << 5);
    if (h->kitty_virtual_placeholder) v |= (uint16_t)(1U << 7);
    if (h->dirty) v |= (uint16_t)(1U << 8);
    if (h->blank) v |= (uint16_t)(1U << 9);
    return v;
}

static inline void witty_cold_unpack_row_flags(uint16_t v, WittyPageRow *h) {
    h->wrap = (v & (1U << 0)) != 0;
    h->wrap_continuation = (v & (1U << 1)) != 0;
    h->grapheme = (v & (1U << 2)) != 0;
    h->styled = (v & (1U << 3)) != 0;
    h->hyperlink = (v & (1U << 4)) != 0;
    h->semantic_prompt = (uint64_t)((v >> 5) & 0x3U);
    h->kitty_virtual_placeholder = (v & (1U << 7)) != 0;
    h->dirty = (v & (1U << 8)) != 0;
    h->blank = (v & (1U << 9)) != 0;
}

static inline void witty_cold_ascii_signatures(uint64_t *out_tmpl, uint64_t *out_mask) {
    WittyPageCell tmpl;
    WittyPageCell mask;
    memset(&tmpl, 0, sizeof(tmpl));
    memset(&mask, 0, sizeof(mask));
    tmpl.content_tag = 0;
    mask.content_tag = 3;
    mask.codepoint = 0x1FFFFFU ^ 0x7FU;
    mask.style_id = 0xFFFFU;
    mask.wide = 3;
    mask.is_protected = 1;
    mask.has_hyperlink = 1;
    mask.semantic_content = 3;
    memcpy(out_tmpl, &tmpl, sizeof(uint64_t));
    memcpy(out_mask, &mask, sizeof(uint64_t));
}

typedef struct WittyOffsetMapHeader {
    uint32_t values_offset;
    uint32_t keys_offset;
    uint32_t capacity;
    uint32_t size;
} WittyOffsetMapHeader;

typedef struct WittyGraphemeAlloc {
    size_t len;
    uint32_t offset;
} WittyGraphemeAlloc;

static inline uint64_t witty_cold_wyhash_mix(uint64_t a, uint64_t b) {
#if defined(__SIZEOF_INT128__)
    __uint128_t r = (__uint128_t)a * (__uint128_t)b;
    return (uint64_t)r ^ (uint64_t)(r >> 64);
#else
    uint64_t ha = a >> 32, la = (uint32_t)a;
    uint64_t hb = b >> 32, lb = (uint32_t)b;
    uint64_t rh = ha * hb, rm0 = ha * lb, rm1 = hb * la, rl = la * lb;
    uint64_t t = rl + (rm0 << 32);
    uint64_t c = (t < rl) ? 1ULL : 0ULL;
    uint64_t lo = t + (rm1 << 32);
    c += (lo < t) ? 1ULL : 0ULL;
    uint64_t hi = rh + (rm0 >> 32) + (rm1 >> 32) + c;
    return lo ^ hi;
#endif
}

// Exact match for internal_hash.auto_hash_u32 (Zig 0.15.2 Wyhash over 4 LE bytes).
static inline uint64_t witty_cold_auto_hash_u32(uint32_t value) {
    static const uint64_t s0 = 0xa0761d6478bd642fULL;
    static const uint64_t s1 = 0xe7037ed1a0b428dbULL;
    uint64_t state0 = witty_cold_wyhash_mix(s0, s1);
    uint64_t v64 = (uint64_t)value;
    uint64_t ab = (v64 << 32) | v64;
    uint64_t a = ab ^ s1;
    uint64_t b = ab ^ state0;
#if defined(__SIZEOF_INT128__)
    __uint128_t r = (__uint128_t)a * (__uint128_t)b;
    uint64_t low = (uint64_t)r;
    uint64_t high = (uint64_t)(r >> 64);
    return witty_cold_wyhash_mix(low ^ s0 ^ 4ULL, high ^ s1);
#else
    uint64_t ha = a >> 32, la = (uint32_t)a;
    uint64_t hb = b >> 32, lb = (uint32_t)b;
    uint64_t rh = ha * hb, rm0 = ha * lb, rm1 = hb * la, rl = la * lb;
    uint64_t t = rl + (rm0 << 32);
    uint64_t c = (t < rl) ? 1ULL : 0ULL;
    uint64_t low = t + (rm1 << 32);
    c += (low < t) ? 1ULL : 0ULL;
    uint64_t high = rh + (rm0 >> 32) + (rm1 >> 32) + c;
    return witty_cold_wyhash_mix(low ^ s0 ^ 4ULL, high ^ s1);
#endif
}

static inline int witty_cold_lookup_grapheme(
    const uint8_t *base,
    uint32_t meta_offset,
    uint32_t mem_len,
    uint32_t key,
    uint32_t *out_offset,
    uint32_t *out_len
) {
#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ != __ORDER_LITTLE_ENDIAN__
    (void)base;
    (void)meta_offset;
    (void)mem_len;
    (void)key;
    (void)out_offset;
    (void)out_len;
    return -1;
#else
    if (meta_offset < sizeof(WittyOffsetMapHeader) || meta_offset > mem_len) {
        return -1;
    }
    const uint8_t *meta = base + meta_offset;
    WittyOffsetMapHeader hdr;
    memcpy(&hdr, meta - sizeof(WittyOffsetMapHeader), sizeof(hdr));
    if (hdr.size == 0U || hdr.capacity == 0U || (hdr.capacity & (hdr.capacity - 1U)) != 0U) {
        return 0;
    }
    const uint64_t avail = (uint64_t)(mem_len - meta_offset);
    if ((uint64_t)hdr.capacity > avail) {
        return -1;
    }
    const uint64_t keys_bytes = (uint64_t)hdr.capacity * 4ULL;
    const uint64_t vals_bytes = (uint64_t)hdr.capacity * sizeof(WittyGraphemeAlloc);
    if ((uint64_t)hdr.keys_offset > avail || keys_bytes > avail - (uint64_t)hdr.keys_offset
        || (uint64_t)hdr.values_offset > avail || vals_bytes > avail - (uint64_t)hdr.values_offset) {
        return -1;
    }
    const uint8_t *keys_bytes_ptr = meta + hdr.keys_offset;
    const uint8_t *vals_bytes_ptr = meta + hdr.values_offset;
    const uint64_t hash = witty_cold_auto_hash_u32(key);
    const uint32_t mask = hdr.capacity - 1U;
    const uint8_t fp = (uint8_t)(hash >> 57);
    uint32_t idx = (uint32_t)(hash & (uint64_t)mask);
    uint32_t limit = hdr.capacity;
    while (meta[idx] != 0x00U && limit > 0U) {
        if ((meta[idx] & 0x80U) != 0U && (meta[idx] & 0x7FU) == fp) {
            uint32_t stored_key = witty_cold_read_u32(keys_bytes_ptr + (size_t)idx * 4U);
            if (stored_key == key) {
                WittyGraphemeAlloc alloc;
                memcpy(&alloc, vals_bytes_ptr + (size_t)idx * sizeof(WittyGraphemeAlloc), sizeof(alloc));
                *out_offset = alloc.offset;
                *out_len = (uint32_t)alloc.len;
                return 1;
            }
        }
        limit--;
        idx = (idx + 1U) & mask;
    }
    return 0;
#endif
}

// Fast single-pass C row serializer for rows without hyperlinks.
// Encodes rows [start_y .. size_rows) into dst starting at dst_pos, handling
// both plain rows and grapheme rows directly in C, and returning the new dst
// offset. Stops and sets *out_next_y if a row contains hyperlinks or requires
// a larger scratch buffer than dst_cap.
static inline uint32_t witty_cold_pack_rows_batch(
    const uint8_t *base,
    uint32_t rows_offset,
    uint32_t grapheme_meta_offset,
    uint32_t mem_len,
    uint16_t start_y,
    uint16_t size_rows,
    uint16_t size_cols,
    uint8_t *dst,
    uint32_t dst_pos,
    uint32_t dst_cap,
    uint16_t *out_next_y
) {
    if (dst_pos > dst_cap) {
        *out_next_y = start_y;
        return dst_pos;
    }
    uint8_t *p = dst + dst_pos;
    uint8_t *const dst_end = dst + dst_cap;
    uint64_t ascii_tmpl = 0;
    uint64_t ascii_mask = 0;
    witty_cold_ascii_signatures(&ascii_tmpl, &ascii_mask);

    uint16_t y = start_y;
    for (; y < size_rows; y++) {
        WittyPageRow hdr_val;
        memcpy(&hdr_val, base + rows_offset + (size_t)y * sizeof(WittyPageRow), sizeof(hdr_val));
        const WittyPageRow *hdr = &hdr_val;
        if (hdr->hyperlink) {
            break;
        }
        uint8_t *row_start = p;
        const uint8_t *cells_bytes = base + hdr->cells_offset;

        uint16_t row_flags = witty_cold_pack_row_flags(hdr);
        uint16_t trimmed = size_cols;
        while (trimmed > 0 && witty_cold_read_u64(cells_bytes + (size_t)(trimmed - 1) * 8U) == 0ULL) {
            trimmed--;
        }
        if (trimmed == 0 && (row_flags & (uint16_t)~(1U << 9)) == 0) {
            if ((size_t)(dst_end - p) < 1U) {
                break;
            }
            *p++ = (row_flags & (1U << 9)) ? 0x02 : 0x00;
            continue;
        }
        if ((size_t)(dst_end - p) < 5U + (size_t)trimmed * 9U) {
            break;
        }

        *p++ = 0x01;
        witty_cold_write_u16(p, row_flags);
        p += 2;
        witty_cold_write_u16(p, trimmed);
        p += 2;

        uint16_t x = 0;
        while (x < trimmed) {
            const uint64_t cell_raw = witty_cold_read_u64(cells_bytes + (size_t)x * 8U);
            if (((cell_raw ^ ascii_tmpl) & ascii_mask) == 0) {
                uint16_t max_run = trimmed - x;
                if (max_run > 127) {
                    max_run = 127;
                }
                uint8_t *len_p = p++;
                WittyPageCell c0;
                memcpy(&c0, &cell_raw, sizeof(c0));
                *p++ = (uint8_t)c0.codepoint;
                uint16_t run = 1;
                while (run < max_run) {
                    const uint64_t next_raw = witty_cold_read_u64(cells_bytes + (size_t)(x + run) * 8U);
                    if (((next_raw ^ ascii_tmpl) & ascii_mask) != 0) {
                        break;
                    }
                    WittyPageCell cn;
                    memcpy(&cn, &next_raw, sizeof(cn));
                    *p++ = (uint8_t)cn.codepoint;
                    run++;
                }
                *len_p = (uint8_t)run;
                x += run;
                continue;
            }

            WittyPageCell c_val;
            memcpy(&c_val, &cell_raw, sizeof(c_val));
            const WittyPageCell *c = &c_val;
            if (c->has_hyperlink) {
                p = row_start;
                *out_next_y = y;
                return (uint32_t)(p - dst);
            }
            if (c->content_tag == 1) {
                uint32_t g_off = 0;
                uint32_t g_len = 0;
                uint32_t key = (uint32_t)(hdr->cells_offset + (uint32_t)x * 8U);
                int found = witty_cold_lookup_grapheme(base, grapheme_meta_offset, mem_len, key, &g_off, &g_len);
                if (found < 0 || (found > 0 && g_len > 0xFFFFU)) {
                    p = row_start;
                    *out_next_y = y;
                    return (uint32_t)(p - dst);
                }
                if (found > 0
                    && (uint64_t)g_off + (uint64_t)g_len * 4ULL <= (uint64_t)mem_len) {
                    const size_t need = 11U + (size_t)g_len * 4U + (size_t)(trimmed - x) * 9U;
                    if ((size_t)(dst_end - p) < need) {
                        p = row_start;
                        *out_next_y = y;
                        return (uint32_t)(p - dst);
                    }
                    *p++ = 0xC2;
                    witty_cold_write_u64(p, cell_raw);
                    p += 8;
                    witty_cold_write_u16(p, (uint16_t)g_len);
                    p += 2;
                    if (g_len > 0U) {
                        memcpy(p, base + g_off, (size_t)g_len * 4U);
                        p += (size_t)g_len * 4U;
                    }
                } else {
                    const size_t need = 11U + (size_t)(trimmed - x) * 9U;
                    if ((size_t)(dst_end - p) < need) {
                        p = row_start;
                        *out_next_y = y;
                        return (uint32_t)(p - dst);
                    }
                    *p++ = 0xC2;
                    witty_cold_write_u64(p, cell_raw);
                    p += 8;
                    *p++ = 0;
                    *p++ = 0;
                }
                x++;
                continue;
            }
            if (c->content_tag == 0 && c->codepoint < 0x10000U && c->style_id < 256U
                && !c->is_protected && c->semantic_content == 0) {
                *p++ = 0xC1;
                witty_cold_write_u16(p, (uint16_t)c->codepoint);
                p += 2;
                *p++ = (uint8_t)c->style_id;
                *p++ = (uint8_t)c->wide;
            } else {
                *p++ = 0xC0;
                witty_cold_write_u64(p, cell_raw);
                p += 8;
            }
            x++;
        }
    }

    *out_next_y = y;
    return (uint32_t)(p - dst);
}

// Fast C row deserializer for rows without 0xC2 grapheme/hyperlink cells.
// Decodes starting at row *io_y, stream offset *io_pos. Stops before decoding
// a row that contains a 0xC2 cell? Better: clears/resets at row boundary or
// pauses right at *io_x inside *io_y / *io_pos with *out_trimmed set.
static inline int witty_cold_unpack_rows_batch(
    const uint8_t *src,
    uint32_t src_len,
    uint32_t *io_pos,
    uint8_t *base,
    uint32_t rows_offset,
    uint16_t *io_y,
    uint16_t size_rows,
    int has_styles,
    const uint16_t *style_remap,
    uint32_t style_remap_len,
    uint16_t *out_x,
    uint16_t *out_trimmed
) {
    WittyPageRow *headers = (WittyPageRow *)(base + rows_offset);
    uint32_t pos = *io_pos;
    uint16_t y = *io_y;

    for (; y < size_rows; y++) {
        if (pos >= src_len) {
            break;
        }
        uint8_t kind = src[pos++];
        if (kind == 0x00) {
            continue;
        }
        if (kind == 0x02) {
            headers[y].blank = 1;
            continue;
        }
        uint16_t row_flags = witty_cold_read_u16(src + pos);
        pos += 2;
        uint16_t trimmed = witty_cold_read_u16(src + pos);
        pos += 2;
        witty_cold_unpack_row_flags(row_flags, &headers[y]);

        WittyPageCell *cells = (WittyPageCell *)(base + headers[y].cells_offset);
        uint64_t *u = (uint64_t *)cells;
        uint16_t x = 0;

        while (x < trimmed) {
            uint8_t tag = src[pos++];
            if (tag >= 1U && tag <= 0x7FU) {
                uint16_t run = (uint16_t)tag;
                for (uint16_t i = 0; i < run; i++) {
                    WittyPageCell c;
                    memset(&c, 0, sizeof(c));
                    c.content_tag = 0;
                    c.codepoint = (uint32_t)src[pos + i];
                    cells[x + i] = c;
                }
                pos += run;
                x += run;
                continue;
            }
            if (tag >= 0x80U && tag <= 0xBFU) {
                uint16_t rep = (uint16_t)(tag & 0x3FU) + 4U;
                uint8_t sub = src[pos++];
                uint64_t raw = 0;
                if (sub == 0x01) {
                    WittyPageCell c;
                    memset(&c, 0, sizeof(c));
                    c.content_tag = 0;
                    c.codepoint = (uint32_t)src[pos++];
                    memcpy(&raw, &c, sizeof(raw));
                } else {
                    raw = witty_cold_read_u64(src + pos);
                    pos += 8;
                    if (has_styles) {
                        WittyPageCell c;
                        memcpy(&c, &raw, sizeof(c));
                        if (c.style_id != 0 && (uint32_t)c.style_id < style_remap_len) {
                            c.style_id = style_remap[c.style_id];
                            memcpy(&raw, &c, sizeof(raw));
                        }
                    }
                }
                for (uint16_t i = 0; i < rep; i++) {
                    u[x + i] = raw;
                }
                x += rep;
                continue;
            }
            if (tag == 0xC1) {
                uint16_t cp = witty_cold_read_u16(src + pos);
                pos += 2;
                uint8_t sid = src[pos++];
                uint8_t w = src[pos++];
                uint16_t mapped_sid = 0;
                if (has_styles && sid != 0 && (uint32_t)sid < style_remap_len) {
                    mapped_sid = style_remap[sid];
                }
                WittyPageCell c;
                memset(&c, 0, sizeof(c));
                c.content_tag = 0;
                c.codepoint = (uint32_t)cp;
                c.style_id = mapped_sid;
                c.wide = w;
                cells[x] = c;
                x++;
                continue;
            }
            if (tag == 0xC0) {
                uint64_t raw = witty_cold_read_u64(src + pos);
                pos += 8;
                if (has_styles) {
                    WittyPageCell c;
                    memcpy(&c, &raw, sizeof(c));
                    if (c.style_id != 0 && (uint32_t)c.style_id < style_remap_len) {
                        c.style_id = style_remap[c.style_id];
                        memcpy(&raw, &c, sizeof(raw));
                    }
                }
                u[x] = raw;
                x++;
                continue;
            }
            // 0xC2: hand back exact cell position (pos points right at 8-byte raw cell).
            *io_y = y;
            *io_pos = pos;
            *out_x = x;
            *out_trimmed = trimmed;
            return 1;
        }
    }

    *io_y = y;
    *io_pos = pos;
    *out_x = 0;
    *out_trimmed = 0;
    return 0;
}

static inline uint32_t witty_cold_lz_hash4(const uint8_t *p) {
    uint32_t v = witty_cold_read_u32(p);
    return ((v * 2654435761U) >> (32U - WITTY_COLD_LZ_HASH_BITS)) & (WITTY_COLD_LZ_HASH_SIZE - 1U);
}

static inline uint8_t *witty_cold_emit_ext_len(uint8_t *op, uint32_t extra) {
    while (extra >= 255U) {
        *op++ = 255U;
        extra -= 255U;
    }
    *op++ = (uint8_t)extra;
    return op;
}

// Fast pointer-based LZ4-style hash compressor with skip-step acceleration
// and 8-byte match extension. Returns compressed size, or 0 if expansion
// prevents at least 16 bytes of savings.
static inline uint32_t witty_lz4_compress_fast(
    const uint8_t *src,
    uint32_t src_len,
    uint8_t *dst,
    uint32_t dst_cap,
    uint32_t *hash_buf
) {
    if (src_len < 16U || dst_cap < 16U) {
        return 0;
    }
    memset(hash_buf, 0, WITTY_COLD_LZ_HASH_SIZE * sizeof(uint32_t));

    const uint32_t savings_limit = (src_len > 16U) ? (src_len - 16U) : 0U;
    const uint32_t effective_limit = (dst_cap < savings_limit) ? dst_cap : savings_limit;
    if (effective_limit == 0U) {
        return 0;
    }

    uint8_t *op = dst;
    uint8_t *const dst_end = dst + effective_limit;
    const uint8_t *const src_end = src + src_len;
    const uint8_t *const mf_limit = src_end - 12U;

    uint32_t ip = 0;
    uint32_t anchor = 0;
    uint32_t step_ctr = 1U << 7;

    if (ip < src_len - 12U) {
        while (src + ip < mf_limit) {
            uint32_t h = witty_cold_lz_hash4(src + ip);
            uint32_t cand = hash_buf[h];
            hash_buf[h] = ip + 1U;

            if (cand == 0U) {
                ip += (step_ctr++ >> 7);
                continue;
            }
            uint32_t cpos = cand - 1U;
            uint32_t offset = ip - cpos;
            if (offset == 0U || offset > 65535U ||
                witty_cold_read_u32(src + cpos) != witty_cold_read_u32(src + ip)) {
                ip += (step_ctr++ >> 7);
                continue;
            }

            step_ctr = 1U << 7;

            uint32_t mlen = 4U;
            const uint8_t *m_a = src + cpos + 4U;
            const uint8_t *m_b = src + ip + 4U;
            const uint8_t *m_end = src_end - 8U;
            while (m_b <= m_end) {
                uint64_t a = witty_cold_read_u64(m_a);
                uint64_t b = witty_cold_read_u64(m_b);
                uint64_t diff = a ^ b;
                if (diff != 0ULL) {
#if defined(__clang__) || defined(__GNUC__)
                    mlen += (uint32_t)(__builtin_ctzll(diff) >> 3);
#else
                    while (src[cpos + mlen] == src[ip + mlen]) {
                        mlen++;
                    }
#endif
                    goto match_len_done;
                }
                m_a += 8;
                m_b += 8;
                mlen += 8U;
            }
            while (src + ip + mlen < src_end && src[cpos + mlen] == src[ip + mlen]) {
                mlen++;
            }

match_len_done:;
            uint32_t lit_len = ip - anchor;
            uint32_t m_extra = mlen - 4U;
            if (op + 1U + (lit_len / 255U + 1U) + lit_len + 2U + (m_extra / 255U + 1U) >= dst_end) {
                return 0;
            }

            uint8_t lit_nib = (lit_len >= 15U) ? 15U : (uint8_t)lit_len;
            uint8_t m_nib = (m_extra >= 15U) ? 15U : (uint8_t)m_extra;
            *op++ = (uint8_t)((lit_nib << 4) | m_nib);
            if (lit_len >= 15U) {
                op = witty_cold_emit_ext_len(op, lit_len - 15U);
            }
            if (lit_len > 0U) {
                memcpy(op, src + anchor, lit_len);
                op += lit_len;
            }
            witty_cold_write_u16(op, (uint16_t)offset);
            op += 2;
            if (m_extra >= 15U) {
                op = witty_cold_emit_ext_len(op, m_extra - 15U);
            }

            ip += mlen;
            anchor = ip;
        }
    }

    uint32_t rem_lit = src_len - anchor;
    if (op + 1U + (rem_lit / 255U + 1U) + rem_lit >= dst_end) {
        return 0;
    }
    uint8_t lit_nib = (rem_lit >= 15U) ? 15U : (uint8_t)rem_lit;
    *op++ = (uint8_t)(lit_nib << 4);
    if (rem_lit >= 15U) {
        op = witty_cold_emit_ext_len(op, rem_lit - 15U);
    }
    if (rem_lit > 0U) {
        memcpy(op, src + anchor, rem_lit);
        op += rem_lit;
    }

    return (uint32_t)(op - dst);
}

static inline uint32_t witty_lz4_decompress_fast(
    const uint8_t *src,
    uint32_t src_len,
    uint8_t *dst,
    uint32_t raw_len
) {
    const uint8_t *ip = src;
    const uint8_t *const src_end = src + src_len;
    uint8_t *op = dst;
    uint8_t *const dst_end = dst + raw_len;

    while (ip < src_end) {
        uint8_t tok = *ip++;
        uint32_t lit_len = (uint32_t)(tok >> 4);
        if (lit_len == 15U) {
            while (ip < src_end) {
                uint8_t b = *ip++;
                lit_len += (uint32_t)b;
                if (b < 255U) {
                    break;
                }
            }
        }
        if ((uint32_t)(src_end - ip) < lit_len || (uint32_t)(dst_end - op) < lit_len) {
            return 0;
        }
        if (lit_len > 0U) {
            memcpy(op, ip, lit_len);
            ip += lit_len;
            op += lit_len;
        }
        if (ip >= src_end) {
            break;
        }

        if ((uint32_t)(src_end - ip) < 2U) {
            return 0;
        }
        uint32_t offset = (uint32_t)witty_cold_read_u16(ip);
        ip += 2;
        if (offset == 0U || offset > (uint32_t)(op - dst)) {
            return 0;
        }

        uint32_t mlen = (uint32_t)(tok & 0x0FU) + 4U;
        if ((tok & 0x0FU) == 15U) {
            while (ip < src_end) {
                uint8_t b = *ip++;
                mlen += (uint32_t)b;
                if (b < 255U) {
                    break;
                }
            }
        }
        if ((uint32_t)(dst_end - op) < mlen) {
            return 0;
        }

        uint8_t *ref = op - offset;
        if (offset == 1U) {
            memset(op, ref[0], mlen);
            op += mlen;
        } else if (offset >= mlen) {
            memcpy(op, ref, mlen);
            op += mlen;
        } else {
            while (mlen-- > 0U) {
                *op++ = *ref++;
            }
        }
    }

    return (uint32_t)(op - dst);
}

#endif
