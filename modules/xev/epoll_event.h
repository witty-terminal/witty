#pragma once

// On x86-64 Linux the kernel's struct epoll_event is packed: its 64-bit data
// follows the 32-bit events at offset 4. glibc marks it with __attribute__,
// which <sys/cdefs.h> drops for compilers that do not define __GNUC__, such as
// TinyCC, leaving data at offset 8. TinyCC honors #pragma pack, so apply it to
// the epoll declarations alone; their dependencies are included first.
#if defined(__TINYC__) && defined(__x86_64__)
#include <stdint.h>
#include <sys/types.h>
#include <signal.h>
#pragma pack(push, 1)
#include <sys/epoll.h>
#pragma pack(pop)
#else
#include <sys/epoll.h>
#endif
