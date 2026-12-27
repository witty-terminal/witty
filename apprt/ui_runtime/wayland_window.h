#ifndef WITTY_UI_WAYLAND_WINDOW_H
#define WITTY_UI_WAYLAND_WINDOW_H

#include <dlfcn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>

#define WITTY_WL_SURFACE_SET_OPAQUE_REGION 4
#define WITTY_WL_SURFACE_COMMIT 6

typedef void (*witty_wl_proxy_marshal_fn)(void *proxy, uint32_t opcode, ...);
typedef int (*witty_wl_display_flush_fn)(void *display);

static inline void *witty_ui_wayland_lib(void) {
    static void *lib = NULL;
    static bool searched = false;
    if (!searched) {
        searched = true;
        lib = dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_NOLOAD);
        if (!lib) {
            lib = dlopen("libwayland-client.so.0", RTLD_LAZY | RTLD_LOCAL);
        }
    }
    return lib;
}

static inline void witty_ui_wayland_set_translucent(void *display, void *surface, bool translucent) {
    if (!display || !surface || !translucent) {
        return;
    }
    witty_wl_proxy_marshal_fn marshal_fn =
        (witty_wl_proxy_marshal_fn)dlsym(RTLD_DEFAULT, "wl_proxy_marshal");
    witty_wl_display_flush_fn flush_fn =
        (witty_wl_display_flush_fn)dlsym(RTLD_DEFAULT, "wl_display_flush");
    if (!marshal_fn || !flush_fn) {
        void *lib = witty_ui_wayland_lib();
        if (lib) {
            if (!marshal_fn) {
                marshal_fn = (witty_wl_proxy_marshal_fn)dlsym(lib, "wl_proxy_marshal");
            }
            if (!flush_fn) {
                flush_fn = (witty_wl_display_flush_fn)dlsym(lib, "wl_display_flush");
            }
        }
    }
    if (!marshal_fn || !flush_fn) {
        return;
    }
    /* Passing NULL clears wl_surface opaque_region so Wayland compositors apply
       compositor blur and alpha transparency behind translucent panes. */
    marshal_fn(surface, WITTY_WL_SURFACE_SET_OPAQUE_REGION, NULL);
    marshal_fn(surface, WITTY_WL_SURFACE_COMMIT);
    flush_fn(display);
}

#endif
