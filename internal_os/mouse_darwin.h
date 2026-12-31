#ifndef WITTY_INTERNAL_OS_MOUSE_DARWIN_H
#define WITTY_INTERNAL_OS_MOUSE_DARWIN_H

#include <math.h>
#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
#include <objc/message.h>
#include <objc/runtime.h>
#endif
#include <stdint.h>

#if !defined(V3CACHE_NATIVE_INTERFACE) || defined(V3CACHE_NATIVE_OWNER)
// Read the original units while Sokol is dispatching scrollWheel: synchronously.
static inline int witty_current_scroll(double *x, double *y) {
    id (*send)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id app = send((id)objc_getClass("NSApplication"), sel_registerName("sharedApplication"));
    id event = send(app, sel_registerName("currentEvent"));
    if (!event || ((unsigned long (*)(id, SEL))objc_msgSend)(event, sel_registerName("type")) != 22)
        return -1; // NSEventTypeScrollWheel
    double (*delta)(id, SEL) = (double (*)(id, SEL))objc_msgSend;
    *x = delta(event, sel_registerName("scrollingDeltaX"));
    *y = delta(event, sel_registerName("scrollingDeltaY"));
    return ((BOOL (*)(id, SEL))objc_msgSend)(event, sel_registerName("hasPreciseScrollingDeltas")) != 0;
}

static inline int witty_internal_os_click_interval(uint32_t *value) {
    Class cls = objc_getClass("NSEvent");
    if (cls == NULL) return 0;
    SEL selector = sel_registerName("doubleClickInterval");
    double interval = ((double (*)(id, SEL))objc_msgSend)((id)cls, selector);
    *value = (uint32_t)ceil(interval * 1000.0);
    return 1;
}
#endif

#endif
