#ifndef WITTY_GHOSTTY_SIMD_H
#define WITTY_GHOSTTY_SIMD_H
#include <stdint.h>
#include <stddef.h>

#if !defined(__TINYC__) && (defined(__GNUC__) || defined(__clang__))
#if defined(__AVX2__)
#include <immintrin.h>
#elif defined(__SSE2__)
#include <emmintrin.h>
#elif defined(__aarch64__)
#include <arm_neon.h>
#endif
#endif

// ABI declarations from Ghostty src/simd/*.zig, matching the reused C++.
size_t ghostty_simd_base64_max_length(const unsigned char *, size_t);
size_t ghostty_simd_base64_decode(const unsigned char *, size_t, unsigned char *);
size_t ghostty_simd_index_of(uint8_t, const unsigned char *, size_t);
int8_t ghostty_simd_codepoint_width(uint32_t);
size_t ghostty_simd_decode_utf8_until_control_seq(const unsigned char *, size_t,
                                               uint32_t *, size_t *);

// Return the number of leading printable ASCII bytes (0x20..0x7E) using
// SIMD bitmask comparisons on x86_64/ARM64 with a scalar tail.
static inline size_t witty_simd_scan_ascii_printable(const uint8_t *ptr, size_t len) {
  size_t i = 0;
#if !defined(__TINYC__) && (defined(__GNUC__) || defined(__clang__))
#if defined(__AVX2__)
  if (len >= 32) {
    const __m256i lo32 = _mm256_set1_epi8(0x20);
    const __m256i del32 = _mm256_set1_epi8(0x7F);
    for (; i + 32 <= len; i += 32) {
      const __m256i v = _mm256_loadu_si256((const __m256i *)(ptr + i));
      const __m256i bad = _mm256_or_si256(_mm256_cmpgt_epi8(lo32, v),
                                          _mm256_cmpeq_epi8(v, del32));
      const uint32_t mask = (uint32_t)_mm256_movemask_epi8(bad);
      if (mask != 0) {
        return i + (size_t)__builtin_ctz(mask);
      }
    }
  }
#endif
#if defined(__AVX2__) || defined(__SSE2__)
  if (i + 16 <= len) {
    const __m128i lo16 = _mm_set1_epi8(0x20);
    const __m128i del16 = _mm_set1_epi8(0x7F);
    for (; i + 16 <= len; i += 16) {
      const __m128i v = _mm_loadu_si128((const __m128i *)(ptr + i));
      const __m128i bad = _mm_or_si128(_mm_cmpgt_epi8(lo16, v),
                                       _mm_cmpeq_epi8(v, del16));
      const uint32_t mask = (uint32_t)_mm_movemask_epi8(bad);
      if (mask != 0) {
        return i + (size_t)__builtin_ctz(mask);
      }
    }
  }
#elif defined(__aarch64__) && (defined(__LITTLE_ENDIAN__) || (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__))
  if (len >= 16) {
    const uint8x16_t lo = vdupq_n_u8(0x20);
    const uint8x16_t hi = vdupq_n_u8(0x7E);
    for (; i + 16 <= len; i += 16) {
      const uint8x16_t v = vld1q_u8(ptr + i);
      const uint8x16_t bad = vorrq_u8(vcltq_u8(v, lo), vcgtq_u8(v, hi));
      if (vmaxvq_u8(bad) != 0) {
        const uint8x8_t nib = vshrn_n_u16(vreinterpretq_u16_u8(bad), 4);
        const uint64_t m64 = vget_lane_u64(vreinterpret_u64_u8(nib), 0);
        if (m64 != 0) {
          return i + (size_t)(__builtin_ctzll(m64) >> 2);
        }
      }
    }
  }
#endif
#endif
  for (; i < len; ++i) {
    const uint8_t b = ptr[i];
    if (b < 0x20 || b > 0x7E) {
      return i;
    }
  }
  return len;
}

// Return the number of leading 7-bit non-C0 bytes (0x20..0x7F), safe for
// bulk APC/OSC payload scanning without hitting BEL/ESC/C0/C1/UTF-8 bytes.
static inline size_t witty_simd_scan_ascii_0x20_0x7f(const uint8_t *ptr, size_t len) {
  size_t i = 0;
#if !defined(__TINYC__) && (defined(__GNUC__) || defined(__clang__))
#if defined(__AVX2__)
  if (len >= 32) {
    const __m256i lo32 = _mm256_set1_epi8(0x20);
    for (; i + 32 <= len; i += 32) {
      const __m256i v = _mm256_loadu_si256((const __m256i *)(ptr + i));
      const __m256i bad = _mm256_cmpgt_epi8(lo32, v);
      const uint32_t mask = (uint32_t)_mm256_movemask_epi8(bad);
      if (mask != 0) {
        return i + (size_t)__builtin_ctz(mask);
      }
    }
  }
#endif
#if defined(__AVX2__) || defined(__SSE2__)
  if (i + 16 <= len) {
    const __m128i lo16 = _mm_set1_epi8(0x20);
    for (; i + 16 <= len; i += 16) {
      const __m128i v = _mm_loadu_si128((const __m128i *)(ptr + i));
      const __m128i bad = _mm_cmpgt_epi8(lo16, v);
      const uint32_t mask = (uint32_t)_mm_movemask_epi8(bad);
      if (mask != 0) {
        return i + (size_t)__builtin_ctz(mask);
      }
    }
  }
#elif defined(__aarch64__) && (defined(__LITTLE_ENDIAN__) || (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__))
  if (len >= 16) {
    const int8x16_t lo = vdupq_n_s8(0x20);
    for (; i + 16 <= len; i += 16) {
      const int8x16_t v = vreinterpretq_s8_u8(vld1q_u8(ptr + i));
      const uint8x16_t bad = vcltq_s8(v, lo);
      if (vmaxvq_u8(bad) != 0) {
        const uint8x8_t nib = vshrn_n_u16(vreinterpretq_u16_u8(bad), 4);
        const uint64_t m64 = vget_lane_u64(vreinterpret_u64_u8(nib), 0);
        if (m64 != 0) {
          return i + (size_t)(__builtin_ctzll(m64) >> 2);
        }
      }
    }
  }
#endif
#endif
  for (; i < len; ++i) {
    const uint8_t b = ptr[i];
    if (b < 0x20 || b >= 0x80) {
      return i;
    }
  }
  return len;
}
#endif
