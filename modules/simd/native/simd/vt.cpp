// Generates code for every target that this compiler can support.
#undef HWY_TARGET_INCLUDE
#define HWY_TARGET_INCLUDE "simd/vt.cpp"  // this file
#include <hwy/foreach_target.h>           // must come before highway.h
#include <hwy/highway.h>

#include <simdutf.h>

#include <simd/index_of.h>
#include <simd/vt.h>

#ifndef WITTY_SIMD_VT_SCALAR_HELPERS_DEFINED
#define WITTY_SIMD_VT_SCALAR_HELPERS_DEFINED
namespace ghostty {

static inline bool IsContinuationByteScalar(uint8_t b) {
  return (b & 0xC0u) == 0x80u;
}

static inline bool IsValidSecondByteScalar(uint8_t b0, uint8_t b1) {
  if (b0 == 0xE0u) return b1 >= 0xA0u && b1 <= 0xBFu;
  if (b0 == 0xEDu) return b1 >= 0x80u && b1 <= 0x9Fu;
  if (b0 == 0xF0u) return b1 >= 0x90u && b1 <= 0xBFu;
  if (b0 == 0xF4u) return b1 >= 0x80u && b1 <= 0x8Fu;
  return IsContinuationByteScalar(b1);
}

// Unicode Standard Table 3-7 maximal subpart length at an invalid position.
// Caller must ensure count >= 1.
static inline size_t MaximalSubpartLengthScalar(
    const uint8_t* HWY_RESTRICT input,
    size_t count) {
  const uint8_t b0 = input[0];
  if (b0 >= 0xC2u && b0 <= 0xDFu) {
    return 1;
  }
  if (b0 >= 0xE0u && b0 <= 0xEFu) {
    if (count < 2 || !IsValidSecondByteScalar(b0, input[1])) {
      return 1;
    }
    if (count < 3 || !IsContinuationByteScalar(input[2])) {
      return 2;
    }
    return 1;
  }
  if (b0 >= 0xF0u && b0 <= 0xF4u) {
    if (count < 2 || !IsValidSecondByteScalar(b0, input[1])) {
      return 1;
    }
    if (count < 3 || !IsContinuationByteScalar(input[2])) {
      return 2;
    }
    if (count < 4 || !IsContinuationByteScalar(input[3])) {
      return 3;
    }
    return 1;
  }
  // Overlong/invalid lead byte (0xC0..0xC1, 0xF5..0xFF) or bare continuation (0x80..0xBF).
  return 1;
}

// Trim trailing bytes only if they form a valid incomplete prefix under
// Unicode Standard Table 3-7.
static inline size_t TrimPartialUTF8Scalar(const uint8_t* HWY_RESTRICT input,
                                           size_t rem) {
  if (rem >= 1) {
    const uint8_t b0 = input[rem - 1];
    if (b0 >= 0xC2u && b0 <= 0xF4u) {
      return rem - 1;
    }
  }
  if (rem >= 2) {
    const uint8_t b0 = input[rem - 2];
    const uint8_t b1 = input[rem - 1];
    if (b0 >= 0xE0u && b0 <= 0xF4u && IsValidSecondByteScalar(b0, b1)) {
      return rem - 2;
    }
  }
  if (rem >= 3) {
    const uint8_t b0 = input[rem - 3];
    const uint8_t b1 = input[rem - 2];
    const uint8_t b2 = input[rem - 1];
    if (b0 >= 0xF0u && b0 <= 0xF4u && IsValidSecondByteScalar(b0, b1) &&
        IsContinuationByteScalar(b2)) {
      return rem - 3;
    }
  }
  return rem;
}

// Zero-allocation scalar decoding of UTF-8 into UTF-32 with Unicode Standard
// Table 3-7 maximal-subpart U+FFFD replacement.
static size_t DecodeUTF8WithReplacementScalar(const uint8_t* HWY_RESTRICT input,
                                              size_t count,
                                              char32_t* output) {
  size_t i = 0;
  size_t out = 0;
  while (i < count) {
    const uint8_t b0 = input[i];
    if (b0 < 0x80u) {
      output[out++] = static_cast<char32_t>(b0);
      ++i;
      continue;
    }
    if (b0 >= 0xC2u && b0 <= 0xDFu) {
      if (i + 1 < count && IsContinuationByteScalar(input[i + 1])) {
        output[out++] =
            (static_cast<char32_t>(b0 & 0x1Fu) << 6) |
            static_cast<char32_t>(input[i + 1] & 0x3Fu);
        i += 2;
        continue;
      }
      output[out++] = 0xFFFDu;
      i += MaximalSubpartLengthScalar(input + i, count - i);
      continue;
    }
    if (b0 >= 0xE0u && b0 <= 0xEFu) {
      if (i + 2 < count) {
        const uint8_t b1 = input[i + 1];
        const uint8_t b2 = input[i + 2];
        if (IsValidSecondByteScalar(b0, b1) && IsContinuationByteScalar(b2)) {
          output[out++] =
              (static_cast<char32_t>(b0 & 0x0Fu) << 12) |
              (static_cast<char32_t>(b1 & 0x3Fu) << 6) |
              static_cast<char32_t>(b2 & 0x3Fu);
          i += 3;
          continue;
        }
      }
      output[out++] = 0xFFFDu;
      i += MaximalSubpartLengthScalar(input + i, count - i);
      continue;
    }
    if (b0 >= 0xF0u && b0 <= 0xF4u) {
      if (i + 3 < count) {
        const uint8_t b1 = input[i + 1];
        const uint8_t b2 = input[i + 2];
        const uint8_t b3 = input[i + 3];
        if (IsValidSecondByteScalar(b0, b1) && IsContinuationByteScalar(b2) &&
            IsContinuationByteScalar(b3)) {
          output[out++] =
              (static_cast<char32_t>(b0 & 0x07u) << 18) |
              (static_cast<char32_t>(b1 & 0x3Fu) << 12) |
              (static_cast<char32_t>(b2 & 0x3Fu) << 6) |
              static_cast<char32_t>(b3 & 0x3Fu);
          i += 4;
          continue;
        }
      }
      output[out++] = 0xFFFDu;
      i += MaximalSubpartLengthScalar(input + i, count - i);
      continue;
    }
    // Overlong/invalid lead byte (0xC0..0xC1, 0xF5..0xFF) or bare continuation (0x80..0xBF).
    output[out++] = 0xFFFDu;
    ++i;
  }
  return out;
}

}  // namespace ghostty
#endif  // WITTY_SIMD_VT_SCALAR_HELPERS_DEFINED

HWY_BEFORE_NAMESPACE();
namespace ghostty {
namespace HWY_NAMESPACE {

namespace hn = hwy::HWY_NAMESPACE;

using T = uint8_t;

// Decode the UTF-8 text in input into output. Returns the number of decoded
// characters. This function assumes output is large enough.
//
// This function handles malformed UTF-8 sequences by inserting a
// replacement character (U+FFFD) and continuing to decode. This function
// will consume the entire input no matter what.
size_t DecodeUTF8(const uint8_t* HWY_RESTRICT input,
                  size_t count,
                  char32_t* output) {
  if (count == 0) {
    return 0;
  }
  if (count < 32) {
    return DecodeUTF8WithReplacementScalar(input, count, output);
  }

  // Assume no errors for the single-pass SIMD fast path.
  const simdutf::result first = simdutf::convert_utf8_to_utf32_with_errors(
      reinterpret_cast<const char*>(input), count, output);
  if (first.error == simdutf::error_code::SUCCESS) {
    return first.count;
  }

  // Re-decode only the validated prefix before the first error, emit one
  // U+FFFD for the exact Table 3-7 maximal subpart, and scan forward with
  // validate_utf8_with_errors so subsequent valid spans decode at SIMD speed.
  size_t pos = 0;
  size_t out = 0;
  if (first.count > 0) {
    out += simdutf::convert_valid_utf8_to_utf32(
        reinterpret_cast<const char*>(input), first.count, output);
    pos = first.count;
  }
  while (pos < count) {
    output[out++] = 0xFFFDu;
    pos += MaximalSubpartLengthScalar(input + pos, count - pos);
    if (pos >= count) {
      break;
    }
    // Skip SIMD dispatch for consecutive clearly-invalid bytes (noisy input).
    while (pos < count) {
      const uint8_t b = input[pos];
      if (b < 0x80u || (b >= 0xC2u && b <= 0xF4u)) {
        break;
      }
      output[out++] = 0xFFFDu;
      ++pos;
    }
    if (pos >= count) {
      break;
    }
    const size_t rem = count - pos;
    if (rem < 32) {
      out += DecodeUTF8WithReplacementScalar(input + pos, rem, output + out);
      break;
    }
    const simdutf::result next = simdutf::validate_utf8_with_errors(
        reinterpret_cast<const char*>(input + pos), rem);
    if (next.error == simdutf::error_code::SUCCESS) {
      out += simdutf::convert_valid_utf8_to_utf32(
          reinterpret_cast<const char*>(input + pos), rem, output + out);
      break;
    }
    if (next.count > 0) {
      out += simdutf::convert_valid_utf8_to_utf32(
          reinterpret_cast<const char*>(input + pos), next.count, output + out);
      pos += next.count;
    }
  }
  return out;
}

/// Decode the UTF-8 text in input into output until an escape
/// character is found. This returns the number of bytes consumed
/// from input and writes the number of decoded characters into
/// output_count.
///
/// This may return a value less than count even with no escape
/// character if the input ends with an incomplete UTF-8 sequence.
/// The caller should check the next byte manually to determine
/// if it is incomplete.
template <class D>
size_t DecodeUTF8UntilControlSeqImpl(D d,
                                     const T* HWY_RESTRICT input,
                                     size_t count,
                                     char32_t* output,
                                     size_t* output_count) {
  const size_t N = hn::Lanes(d);
  const hn::Vec<D> esc_vec = Set(d, 0x1B);
  const hn::Vec<D> msb_vec = Set(d, 0x80);
  const hn::Repartition<uint32_t, D> d32;
  const hn::Rebind<uint8_t, decltype(d32)> d8_q;
  const size_t Q = hn::Lanes(d32);

  // Single-pass fused ASCII scan + widen until we hit 0x1B or non-ASCII (>= 0x80).
  size_t i = 0;
  for (; i + N <= count; i += N) {
    const hn::Vec<D> input_vec = hn::LoadU(d, input + i);
    const auto stop_mask = hn::Or(hn::Eq(input_vec, esc_vec),
                                  hn::Ge(input_vec, msb_vec));
    const intptr_t stop_idx = hn::FindFirstTrue(d, stop_mask);
    if (stop_idx < 0) {
      // Pure ASCII chunk: widen uint8_t -> uint32_t directly in registers.
      hn::StoreU(hn::PromoteTo(d32, hn::LoadU(d8_q, input + i)),
                 d32, reinterpret_cast<uint32_t*>(output + i));
      hn::StoreU(hn::PromoteTo(d32, hn::LoadU(d8_q, input + i + Q)),
                 d32, reinterpret_cast<uint32_t*>(output + i + Q));
      hn::StoreU(hn::PromoteTo(d32, hn::LoadU(d8_q, input + i + Q * 2)),
                 d32, reinterpret_cast<uint32_t*>(output + i + Q * 2));
      hn::StoreU(hn::PromoteTo(d32, hn::LoadU(d8_q, input + i + Q * 3)),
                 d32, reinterpret_cast<uint32_t*>(output + i + Q * 3));
      continue;
    }

    const size_t stop_pos = i + static_cast<size_t>(stop_idx);
    for (; i < stop_pos; ++i) {
      output[i] = static_cast<char32_t>(input[i]);
    }
    if (input[stop_pos] == 0x1B) {
      *output_count = stop_pos;
      return stop_pos;
    }
    // Non-ASCII byte encountered at stop_pos: find ESC in remainder and decode.
    const size_t esc_rem = IndexOfImpl(d, static_cast<uint8_t>(0x1B),
                                       input + stop_pos, count - stop_pos);
    if (esc_rem < count - stop_pos) {
      const size_t tail_decoded =
          DecodeUTF8(input + stop_pos, esc_rem, output + stop_pos);
      *output_count = stop_pos + tail_decoded;
      return stop_pos + esc_rem;
    }
    const size_t trimmed_rem =
        TrimPartialUTF8Scalar(input + stop_pos, count - stop_pos);
    const size_t tail_decoded =
        DecodeUTF8(input + stop_pos, trimmed_rem, output + stop_pos);
    *output_count = stop_pos + tail_decoded;
    return stop_pos + trimmed_rem;
  }

  // Scalar tail for pure-ASCII prefix < N bytes.
  for (; i < count; ++i) {
    const uint8_t b = input[i];
    if (b == 0x1B) {
      *output_count = i;
      return i;
    }
    if (b >= 0x80u) {
      const size_t esc_rem = IndexOfImpl(d, static_cast<uint8_t>(0x1B),
                                         input + i, count - i);
      if (esc_rem < count - i) {
        const size_t tail_decoded =
            DecodeUTF8(input + i, esc_rem, output + i);
        *output_count = i + tail_decoded;
        return i + esc_rem;
      }
      const size_t trimmed_rem =
          TrimPartialUTF8Scalar(input + i, count - i);
      const size_t tail_decoded =
          DecodeUTF8(input + i, trimmed_rem, output + i);
      *output_count = i + tail_decoded;
      return i + trimmed_rem;
    }
    output[i] = static_cast<char32_t>(b);
  }

  *output_count = count;
  return count;
}

size_t DecodeUTF8UntilControlSeq(const uint8_t* HWY_RESTRICT input,
                                 size_t count,
                                 char32_t* output,
                                 size_t* output_count) {
  const hn::ScalableTag<uint8_t> d;
  return DecodeUTF8UntilControlSeqImpl(d, input, count, output, output_count);
}

}  // namespace HWY_NAMESPACE
}  // namespace ghostty
HWY_AFTER_NAMESPACE();

// HWY_ONCE is true for only one of the target passes
#if HWY_ONCE

namespace ghostty {

HWY_EXPORT(DecodeUTF8UntilControlSeq);

size_t DecodeUTF8UntilControlSeq(const uint8_t* HWY_RESTRICT input,
                                 size_t count,
                                 char32_t* output,
                                 size_t* output_count) {
  return HWY_DYNAMIC_DISPATCH(DecodeUTF8UntilControlSeq)(input, count, output,
                                                         output_count);
}

}  // namespace ghostty

extern "C" {

size_t ghostty_simd_decode_utf8_until_control_seq(const uint8_t* HWY_RESTRICT
                                                      input,
                                                  size_t count,
                                                  char32_t* output,
                                                  size_t* output_count) {
  if (count == 0) {
    *output_count = 0;
    return 0;
  }
  // Scan the leading < 32 bytes before paying HWY_DYNAMIC_DISPATCH / IndexOfImpl / simdutf.
  // This catches short UTF-8 runs between SGR escapes (e.g. btop Braille/box-drawing) even
  // when the remaining frame slice is tens of KiB.
  const size_t scan_limit = count < 32 ? count : 32;
  size_t i = 0;
  while (i < scan_limit) {
    const uint8_t b = input[i];
    if (b == 0x1Bu) {
      *output_count = i;
      return i;
    }
    if (b >= 0x80u) {
      break;
    }
    output[i] = static_cast<char32_t>(b);
    ++i;
  }
  if (i == count) {
    *output_count = count;
    return count;
  }
  if (i < scan_limit) {
    for (size_t k = i + 1; k < scan_limit; ++k) {
      if (input[k] == 0x1Bu) {
        const size_t tail_decoded = ghostty::DecodeUTF8WithReplacementScalar(
            input + i, k - i, output + i);
        *output_count = i + tail_decoded;
        return k;
      }
    }
    if (count < 32) {
      const size_t trimmed =
          ghostty::TrimPartialUTF8Scalar(input + i, count - i);
      const size_t tail_decoded = ghostty::DecodeUTF8WithReplacementScalar(
          input + i, trimmed, output + i);
      *output_count = i + tail_decoded;
      return i + trimmed;
    }
  }
  return ghostty::DecodeUTF8UntilControlSeq(input, count, output, output_count);
}

}  // extern "C"

#endif  // HWY_ONCE
