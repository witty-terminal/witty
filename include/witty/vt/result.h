/**
 * @file result.h
 *
 * Result codes for libwitty-vt operations.
 */

#ifndef WITTY_VT_RESULT_H
#define WITTY_VT_RESULT_H

#ifndef GHOSTTY_VT_RESULT_H
#define GHOSTTY_VT_RESULT_H
#endif

/**
 * Result codes for libwitty-vt operations.
 */
typedef enum {
    /** Operation completed successfully */
    GHOSTTY_SUCCESS = 0,
    /** Operation failed due to failed allocation */
    GHOSTTY_OUT_OF_MEMORY = -1,
    /** Operation failed due to invalid value */
    GHOSTTY_INVALID_VALUE = -2,
} GhosttyResult;

typedef GhosttyResult WittyResult;
#define WITTY_SUCCESS GHOSTTY_SUCCESS
#define WITTY_OUT_OF_MEMORY GHOSTTY_OUT_OF_MEMORY
#define WITTY_INVALID_VALUE GHOSTTY_INVALID_VALUE

#endif /* WITTY_VT_RESULT_H */
