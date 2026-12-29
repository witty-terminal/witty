#pragma once

#include <stdint.h>

#if !defined(__TINYC__) && (defined(__clang__) || defined(__GNUC__)) && defined(WITTY_FONT_RES_DIR) && (defined(__ELF__) || defined(__APPLE__))

#if defined(__APPLE__)
#define WITTY_RODATA_SECTION ".section __TEXT,__const\n"
#define WITTY_RODATA_SYM(name) "_" #name
#else
#define WITTY_RODATA_SECTION ".section .rodata.witty_fonts,\"a\",@progbits\n"
#define WITTY_RODATA_SYM(name) #name
#endif

#define WITTY_DEFINE_RODATA_FONT(name, filename) \
	extern const unsigned char witty_rodata_##name##_start[]; \
	extern const unsigned char witty_rodata_##name##_end[]; \
	__asm__( \
		WITTY_RODATA_SECTION \
		".balign 16\n" \
		WITTY_RODATA_SYM(witty_rodata_##name##_start) ":\n" \
		".incbin \"" WITTY_FONT_RES_DIR "/" filename "\"\n" \
		WITTY_RODATA_SYM(witty_rodata_##name##_end) ":\n" \
		".previous\n" \
	); \
	static inline const uint8_t *witty_rodata_##name##_ptr(uint64_t *out_len) { \
		*out_len = (uint64_t)(witty_rodata_##name##_end - witty_rodata_##name##_start); \
		return (const uint8_t *)witty_rodata_##name##_start; \
	}

WITTY_DEFINE_RODATA_FONT(variable, "JetBrainsMono-Variable.ttf")
WITTY_DEFINE_RODATA_FONT(variable_italic, "JetBrainsMono-VariableItalic.ttf")
WITTY_DEFINE_RODATA_FONT(symbols, "SymbolsNerdFont-Regular.ttf")
WITTY_DEFINE_RODATA_FONT(emoji, "NotoColorEmoji.ttf")
WITTY_DEFINE_RODATA_FONT(emoji_text, "NotoEmoji-Regular.ttf")

#endif
