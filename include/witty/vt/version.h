/**
 * @file version.h
 *
 * ABI versioning and runtime version metadata for libwitty-vt.
 */

#ifndef WITTY_VT_VERSION_H
#define WITTY_VT_VERSION_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define WITTY_VT_ABI_VERSION_MAJOR 1u
#define WITTY_VT_ABI_VERSION_MINOR 0u
#define WITTY_VT_ABI_VERSION_PATCH 0u
#define WITTY_VT_ABI_VERSION \
  ((WITTY_VT_ABI_VERSION_MAJOR << 16) | (WITTY_VT_ABI_VERSION_MINOR << 8) | WITTY_VT_ABI_VERSION_PATCH)

/**
 * Return the packed ABI version integer ((major << 16) | (minor << 8) | patch).
 */
uint32_t witty_vt_abi_version(void);

/**
 * Return the null-terminated static library version string (e.g. "0.1.0").
 */
const char* witty_vt_version_string(void);

/**
 * Compatibility alias for witty_vt_abi_version().
 */
uint32_t ghostty_vt_abi_version(void);

#ifdef __cplusplus
}
#endif

#endif /* WITTY_VT_VERSION_H */
