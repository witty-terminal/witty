#ifndef WITTY_UI_WAYLAND_WINDOW_H
#define WITTY_UI_WAYLAND_WINDOW_H

#include <dlfcn.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>

#define WITTY_WL_DISPLAY_GET_REGISTRY 1
#define WITTY_WL_REGISTRY_BIND 0
#define WITTY_WL_COMPOSITOR_CREATE_REGION 1
#define WITTY_WL_REGION_DESTROY 0
#define WITTY_WL_REGION_ADD 1
#define WITTY_WL_SURFACE_SET_OPAQUE_REGION 4
#define WITTY_WL_SURFACE_COMMIT 6

typedef void (*witty_wl_proxy_marshal_fn)(void *proxy, uint32_t opcode, ...);
typedef void *(*witty_wl_proxy_marshal_flags_fn)(void *proxy, uint32_t opcode, const void *interface, uint32_t version, uint32_t flags, ...);
typedef void *(*witty_wl_proxy_marshal_constructor_fn)(void *proxy, uint32_t opcode, const void *interface, ...);
typedef void *(*witty_wl_proxy_marshal_constructor_versioned_fn)(void *proxy, uint32_t opcode, const void *interface, uint32_t version, ...);
typedef int (*witty_wl_proxy_add_listener_fn)(void *proxy, void (**implementation)(void), void *data);
typedef void (*witty_wl_proxy_destroy_fn)(void *proxy);
typedef int (*witty_wl_display_roundtrip_fn)(void *display);
typedef int (*witty_wl_display_flush_fn)(void *display);

typedef struct WittyUiWlRegistryListener {
    void (*global)(void *data, void *registry, uint32_t name, const char *interface, uint32_t version);
    void (*global_remove)(void *data, void *registry, uint32_t name);
} WittyUiWlRegistryListener;

typedef struct WittyUiWaylandOpaqueState {
    void *display;
    void *surface;
    void *compositor;
    uint32_t compositor_name;
    bool region_set;
    bool opaque;
    int32_t width;
    int32_t height;
} WittyUiWaylandOpaqueState;

typedef struct WittyUiWaylandOpaqueOps {
    void *(*bind_compositor)(void *display, uint32_t *out_name);
    void (*destroy_proxy)(void *proxy);
    void *(*create_region)(void *compositor);
    void (*region_add)(void *region, int32_t x, int32_t y, int32_t width, int32_t height);
    void (*region_destroy)(void *region);
    void (*set_opaque_region)(void *surface, void *region);
    void (*commit)(void *surface);
    void (*flush)(void *display);
} WittyUiWaylandOpaqueOps;

typedef struct WittyUiWlApi {
    bool initialized;
    bool available;
    witty_wl_proxy_marshal_fn marshal;
    witty_wl_proxy_marshal_flags_fn marshal_flags;
    witty_wl_proxy_marshal_constructor_fn marshal_constructor;
    witty_wl_proxy_marshal_constructor_versioned_fn marshal_constructor_versioned;
    witty_wl_proxy_add_listener_fn add_listener;
    witty_wl_proxy_destroy_fn proxy_destroy;
    witty_wl_display_roundtrip_fn roundtrip;
    witty_wl_display_flush_fn flush;
    const void *registry_interface;
    const void *compositor_interface;
    const void *region_interface;
} WittyUiWlApi;

static inline bool witty_ui_wayland_opaque_region_dims(bool opaque, int32_t width, int32_t height, int32_t *out_w, int32_t *out_h) {
    if (!opaque) {
        if (out_w) *out_w = 0;
        if (out_h) *out_h = 0;
        return false;
    }
    int32_t w = width > 0 ? width : INT32_MAX;
    int32_t h = height > 0 ? height : INT32_MAX;
    if (out_w) *out_w = w;
    if (out_h) *out_h = h;
    return true;
}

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

static inline void *witty_ui_wayland_sym(void *lib, const char *name) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (!sym && lib) {
        sym = dlsym(lib, name);
    }
    return sym;
}

static inline const WittyUiWlApi *witty_ui_wayland_api(void) {
    static WittyUiWlApi api = {0};
    if (!api.initialized) {
        api.initialized = true;
        void *lib = witty_ui_wayland_lib();
        api.marshal = (witty_wl_proxy_marshal_fn)witty_ui_wayland_sym(lib, "wl_proxy_marshal");
        api.marshal_flags = (witty_wl_proxy_marshal_flags_fn)witty_ui_wayland_sym(lib, "wl_proxy_marshal_flags");
        api.marshal_constructor = (witty_wl_proxy_marshal_constructor_fn)witty_ui_wayland_sym(lib, "wl_proxy_marshal_constructor");
        api.marshal_constructor_versioned = (witty_wl_proxy_marshal_constructor_versioned_fn)witty_ui_wayland_sym(lib, "wl_proxy_marshal_constructor_versioned");
        api.add_listener = (witty_wl_proxy_add_listener_fn)witty_ui_wayland_sym(lib, "wl_proxy_add_listener");
        api.proxy_destroy = (witty_wl_proxy_destroy_fn)witty_ui_wayland_sym(lib, "wl_proxy_destroy");
        api.roundtrip = (witty_wl_display_roundtrip_fn)witty_ui_wayland_sym(lib, "wl_display_roundtrip");
        api.flush = (witty_wl_display_flush_fn)witty_ui_wayland_sym(lib, "wl_display_flush");
        api.registry_interface = witty_ui_wayland_sym(lib, "wl_registry_interface");
        api.compositor_interface = witty_ui_wayland_sym(lib, "wl_compositor_interface");
        api.region_interface = witty_ui_wayland_sym(lib, "wl_region_interface");
        api.available = api.marshal && api.flush && api.add_listener && api.proxy_destroy &&
            api.roundtrip && api.registry_interface && api.compositor_interface && api.region_interface &&
            (api.marshal_flags || (api.marshal_constructor && api.marshal_constructor_versioned));
    }
    return &api;
}

typedef struct WittyUiWlBindCtx {
    const WittyUiWlApi *api;
    void *compositor;
    uint32_t compositor_name;
} WittyUiWlBindCtx;

static void witty_ui_wl_registry_global(void *data, void *registry, uint32_t name, const char *interface, uint32_t version) {
    WittyUiWlBindCtx *ctx = (WittyUiWlBindCtx *)data;
    if (!ctx || ctx->compositor || !interface || strcmp(interface, "wl_compositor") != 0) {
        return;
    }
    uint32_t bind_ver = version > 0 ? 1 : 0;
    if (bind_ver == 0) {
        return;
    }
    if (ctx->api->marshal_flags) {
        ctx->compositor = ctx->api->marshal_flags(
            registry, WITTY_WL_REGISTRY_BIND, ctx->api->compositor_interface, bind_ver, 0,
            name, "wl_compositor", bind_ver, NULL);
    } else if (ctx->api->marshal_constructor_versioned) {
        ctx->compositor = ctx->api->marshal_constructor_versioned(
            registry, WITTY_WL_REGISTRY_BIND, ctx->api->compositor_interface, bind_ver,
            name, "wl_compositor", bind_ver, NULL);
    }
    if (ctx->compositor) {
        ctx->compositor_name = name;
    }
}

static void witty_ui_wl_registry_global_remove(void *data, void *registry, uint32_t name) {
    (void)data;
    (void)registry;
    (void)name;
}

static const WittyUiWlRegistryListener witty_ui_wl_registry_listener = {
    witty_ui_wl_registry_global,
    witty_ui_wl_registry_global_remove,
};

static inline void *witty_ui_wl_bind_compositor(void *display, uint32_t *out_name) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (!api->available || !display) {
        return NULL;
    }
    void *registry = api->marshal_flags
        ? api->marshal_flags(display, WITTY_WL_DISPLAY_GET_REGISTRY, api->registry_interface, 1, 0, NULL)
        : api->marshal_constructor(display, WITTY_WL_DISPLAY_GET_REGISTRY, api->registry_interface, NULL);
    if (!registry) {
        return NULL;
    }
    WittyUiWlBindCtx ctx = {0};
    ctx.api = api;
    api->add_listener(registry, (void (**)(void))&witty_ui_wl_registry_listener, &ctx);
    api->roundtrip(display);
    api->proxy_destroy(registry);
    if (out_name) {
        *out_name = ctx.compositor_name;
    }
    return ctx.compositor;
}

static inline void witty_ui_wl_destroy_proxy(void *proxy) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (api->proxy_destroy && proxy) {
        api->proxy_destroy(proxy);
    }
}

static inline void *witty_ui_wl_create_region(void *compositor) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (!api->available || !compositor) {
        return NULL;
    }
    return api->marshal_flags
        ? api->marshal_flags(compositor, WITTY_WL_COMPOSITOR_CREATE_REGION, api->region_interface, 1, 0, NULL)
        : api->marshal_constructor(compositor, WITTY_WL_COMPOSITOR_CREATE_REGION, api->region_interface, NULL);
}

static inline void witty_ui_wl_region_add(void *region, int32_t x, int32_t y, int32_t width, int32_t height) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (api->marshal && region) {
        api->marshal(region, WITTY_WL_REGION_ADD, x, y, width, height);
    }
}

static inline void witty_ui_wl_region_destroy(void *region) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (api->marshal && region) {
        api->marshal(region, WITTY_WL_REGION_DESTROY);
    }
    if (api->proxy_destroy && region) {
        api->proxy_destroy(region);
    }
}

static inline void witty_ui_wl_set_opaque_region(void *surface, void *region) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (api->marshal && surface) {
        api->marshal(surface, WITTY_WL_SURFACE_SET_OPAQUE_REGION, region);
    }
}

static inline void witty_ui_wl_commit_surface(void *surface) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (api->marshal && surface) {
        api->marshal(surface, WITTY_WL_SURFACE_COMMIT);
    }
}

static inline void witty_ui_wl_flush_display(void *display) {
    const WittyUiWlApi *api = witty_ui_wayland_api();
    if (api->flush && display) {
        api->flush(display);
    }
}

static inline const WittyUiWaylandOpaqueOps *witty_ui_wayland_default_ops(void) {
    static const WittyUiWaylandOpaqueOps ops = {
        witty_ui_wl_bind_compositor,
        witty_ui_wl_destroy_proxy,
        witty_ui_wl_create_region,
        witty_ui_wl_region_add,
        witty_ui_wl_region_destroy,
        witty_ui_wl_set_opaque_region,
        witty_ui_wl_commit_surface,
        witty_ui_wl_flush_display,
    };
    return &ops;
}

static inline bool witty_ui_wayland_sync_opaque_region_ex(
    WittyUiWaylandOpaqueState *state,
    const WittyUiWaylandOpaqueOps *ops,
    void *display,
    void *surface,
    bool opaque,
    int32_t width,
    int32_t height,
    bool commit
) {
    if (!state || !ops || !display || !surface) {
        return false;
    }
    if (state->display != display) {
        if (state->compositor && ops->destroy_proxy) {
            ops->destroy_proxy(state->compositor);
        }
        state->display = display;
        state->surface = surface;
        state->compositor = NULL;
        state->compositor_name = 0;
        state->region_set = false;
        state->opaque = false;
        state->width = 0;
        state->height = 0;
    } else if (state->surface != surface) {
        state->surface = surface;
        state->region_set = false;
        state->opaque = false;
        state->width = 0;
        state->height = 0;
    }

    int32_t target_w = 0;
    int32_t target_h = 0;
    bool want_region = witty_ui_wayland_opaque_region_dims(opaque, width, height, &target_w, &target_h);

    if (want_region) {
        if (state->region_set && state->opaque && state->width == target_w && state->height == target_h) {
            return false;
        }
        if (!state->compositor && ops->bind_compositor) {
            state->compositor = ops->bind_compositor(display, &state->compositor_name);
        }
        if (!state->compositor || !ops->create_region || !ops->region_add || !ops->region_destroy || !ops->set_opaque_region) {
            return false;
        }
        void *region = ops->create_region(state->compositor);
        if (!region) {
            return false;
        }
        ops->region_add(region, 0, 0, target_w, target_h);
        ops->set_opaque_region(surface, region);
        ops->region_destroy(region);
        state->region_set = true;
        state->opaque = true;
        state->width = target_w;
        state->height = target_h;
    } else {
        if (!state->region_set && !state->opaque) {
            /* Always clear once on initial translucent state so compositor knows surface is alpha. */
            if (state->width == -1) {
                return false;
            }
        }
        if (!ops->set_opaque_region) {
            return false;
        }
        ops->set_opaque_region(surface, NULL);
        state->region_set = false;
        state->opaque = false;
        state->width = -1;
        state->height = -1;
    }

    if (commit) {
        if (ops->commit) {
            ops->commit(surface);
        }
        if (ops->flush) {
            ops->flush(display);
        }
    }
    return true;
}

static inline bool witty_ui_wayland_sync_opaque_region(void *display, void *surface, bool opaque, int32_t width, int32_t height, bool commit) {
    static WittyUiWaylandOpaqueState g_state = {0};
    return witty_ui_wayland_sync_opaque_region_ex(
        &g_state, witty_ui_wayland_default_ops(), display, surface, opaque, width, height, commit);
}

static inline void witty_ui_wayland_set_translucent(void *display, void *surface, bool translucent) {
    (void)witty_ui_wayland_sync_opaque_region(display, surface, !translucent, 0, 0, true);
}

#endif
