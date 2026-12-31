#pragma once

#include <stdint.h>

#if !defined(__TINYC__) && (defined(__clang__) || defined(__GNUC__)) && defined(WITTY_FONT_RES_DIR) && (defined(__ELF__) || defined(__APPLE__))

#if defined(__APPLE__)
#define WITTY_RODATA_HOT_SECTION ".section __TEXT,__const\n"
#define WITTY_RODATA_LAZY_SECTION ".section __TEXT,__const\n"
#define WITTY_RODATA_SYM(sym) "_" #sym
#define WITTY_RODATA_LOCAL_SYM(sym) "L" #sym
#define WITTY_RODATA_VIS(sym) ".globl " WITTY_RODATA_SYM(sym) "\n.private_extern " WITTY_RODATA_SYM(sym) "\n"
#define WITTY_RODATA_TYPE_OBJECT(sym) ""
#define WITTY_RODATA_SIZE(sym, expr) ""
#else
/* Keep the hot default font beside regular .rodata and isolate lazy fallback
 * fonts in their own section so ext4 fault-around/readahead does not pull
 * unused italic/emoji pages into idle RSS. */
#define WITTY_RODATA_HOT_SECTION ".section .rodata,\"a\",@progbits\n"
#define WITTY_RODATA_LAZY_SECTION ".section .rodata.zzzz_witty_fonts_lazy,\"a\",@progbits\n"
#define WITTY_RODATA_SYM(sym) #sym
#define WITTY_RODATA_LOCAL_SYM(sym) ".L" #sym
#define WITTY_RODATA_VIS(sym) ".globl " WITTY_RODATA_SYM(sym) "\n.hidden " WITTY_RODATA_SYM(sym) "\n"
#define WITTY_RODATA_TYPE_OBJECT(sym) ".type " WITTY_RODATA_SYM(sym) ",@object\n"
#define WITTY_RODATA_SIZE(sym, expr) ".size " WITTY_RODATA_SYM(sym) "," expr "\n"
#endif

#define WITTY_DEFINE_RODATA_FONT_IN(section, name, filename) \
	extern const unsigned char witty_rodata_##name##_start[] __attribute__((visibility("hidden"))); \
	extern const uint64_t witty_rodata_##name##_len __attribute__((visibility("hidden"))); \
	__asm__( \
		section \
		".balign 4096\n" \
		WITTY_RODATA_VIS(witty_rodata_##name##_start) \
		WITTY_RODATA_TYPE_OBJECT(witty_rodata_##name##_start) \
		WITTY_RODATA_SYM(witty_rodata_##name##_start) ":\n" \
		".incbin \"" WITTY_FONT_RES_DIR "/" filename "\"\n" \
		WITTY_RODATA_LOCAL_SYM(witty_rodata_##name##_end) ":\n" \
		WITTY_RODATA_SIZE(witty_rodata_##name##_start, WITTY_RODATA_LOCAL_SYM(witty_rodata_##name##_end) "-" WITTY_RODATA_SYM(witty_rodata_##name##_start)) \
		".balign 8\n" \
		WITTY_RODATA_VIS(witty_rodata_##name##_len) \
		WITTY_RODATA_TYPE_OBJECT(witty_rodata_##name##_len) \
		WITTY_RODATA_SYM(witty_rodata_##name##_len) ":\n" \
		".quad " WITTY_RODATA_LOCAL_SYM(witty_rodata_##name##_end) "-" WITTY_RODATA_SYM(witty_rodata_##name##_start) "\n" \
		WITTY_RODATA_SIZE(witty_rodata_##name##_len, "8") \
		".previous\n" \
	); \
	static inline const uint8_t *witty_rodata_##name##_ptr(uint64_t *out_len) { \
		*out_len = witty_rodata_##name##_len; \
		return (const uint8_t *)witty_rodata_##name##_start; \
	}

WITTY_DEFINE_RODATA_FONT_IN(WITTY_RODATA_HOT_SECTION, variable, "JetBrainsMono-Variable.ttf")
WITTY_DEFINE_RODATA_FONT_IN(WITTY_RODATA_LAZY_SECTION, symbols, "SymbolsNerdFont-Regular.ttf")
WITTY_DEFINE_RODATA_FONT_IN(WITTY_RODATA_LAZY_SECTION, emoji, "NotoColorEmoji.ttf")
WITTY_DEFINE_RODATA_FONT_IN(WITTY_RODATA_LAZY_SECTION, variable_italic, "JetBrainsMono-VariableItalic.ttf")
WITTY_DEFINE_RODATA_FONT_IN(WITTY_RODATA_LAZY_SECTION, emoji_text, "NotoEmoji-Regular.ttf")

#endif
