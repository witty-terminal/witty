#ifndef WITTY_UI_X11_WINDOW_H
#define WITTY_UI_X11_WINDOW_H

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <X11/Xresource.h>
#include <X11/Xutil.h>
#include "sokol_app.h"

static inline void witty_ui_x11_identify(const char *class_name, const char *instance_name) {
    if (!class_name || !class_name[0]) return;
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return;

    const char *res_name = (instance_name && instance_name[0]) ? instance_name : "witty";
    XClassHint hint = { .res_name = (char *)res_name, .res_class = (char *)class_name };
    XSetClassHint(display, window, &hint);

    unsigned long pid = (unsigned long)getpid();
    Atom pid_prop = XInternAtom(display, "_NET_WM_PID", False);
    XChangeProperty(display, window, pid_prop, XA_CARDINAL, 32, PropModeReplace,
        (const unsigned char *)&pid, 1);

    Atom gtk_app_id = XInternAtom(display, "_GTK_APPLICATION_ID", False);
    Atom utf8_string = XInternAtom(display, "UTF8_STRING", False);
    if (gtk_app_id != None && utf8_string != None) {
        XChangeProperty(display, window, gtk_app_id, utf8_string, 8, PropModeReplace,
            (const unsigned char *)class_name, (int)strlen(class_name));
    }
    XFlush(display);
}

static inline void witty_ui_x11_set_opacity(double opacity) {
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return;
    Atom opacity_atom = XInternAtom(display, "_NET_WM_WINDOW_OPACITY", False);
    if (opacity_atom == None) return;
    if (opacity >= 1.0) {
        XDeleteProperty(display, window, opacity_atom);
    } else {
        double clamped = opacity < 0.0 ? 0.0 : opacity;
        unsigned long value = (unsigned long)(clamped * 0xffffffffu);
        XChangeProperty(display, window, opacity_atom, XA_CARDINAL, 32, PropModeReplace,
            (const unsigned char *)&value, 1);
    }
    XFlush(display);
}

static inline bool witty_ui_x11_resize(unsigned int width, unsigned int height) {
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return false;
    XResizeWindow(display, window, width, height);
    XFlush(display);
    return true;
}

static inline bool witty_ui_x11_move(int x, int y) {
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return false;
    XMoveWindow(display, window, x, y);
    XFlush(display);
    return true;
}

static inline bool witty_ui_x11_get_geometry(int *x, int *y, unsigned int *width, unsigned int *height) {
    if (!x || !y || !width || !height) return false;
    Display *display = (Display *)sapp_x11_get_display();
    Window window = (Window)sapp_x11_get_window();
    if (!display || !window) return false;
    XWindowAttributes attrs;
    if (!XGetWindowAttributes(display, window, &attrs)) return false;
    if (attrs.width <= 0 || attrs.height <= 0) return false;
    int gx = 0;
    int gy = 0;
    Window child = 0;
    if (!XTranslateCoordinates(display, window, DefaultRootWindow(display), 0, 0, &gx, &gy, &child)) {
        gx = attrs.x;
        gy = attrs.y;
    }
    *x = gx;
    *y = gy;
    *width = (unsigned int)attrs.width;
    *height = (unsigned int)attrs.height;
    return true;
}

static inline double witty_ui_x11_scale_resolve(double raw_scale, double xft_dpi, const char *gdk_scale) {
    double scale = (isfinite(raw_scale) && raw_scale > 0.0) ? raw_scale : 0.0;
    if ((scale == 0.0 || scale == 1.0) && isfinite(xft_dpi) && xft_dpi > 0.0) {
        scale = xft_dpi / 96.0;
    }
    if ((scale <= 0.0 || scale == 1.0) && gdk_scale && gdk_scale[0]) {
        double parsed = atof(gdk_scale);
        if (isfinite(parsed) && parsed > 0.0) {
            scale = parsed;
        }
    }
    if (!isfinite(scale) || scale <= 0.0) {
        return 1.0;
    }
    if (scale < 0.5) return 0.5;
    if (scale > 8.0) return 8.0;
    return scale;
}

static inline double witty_ui_x11_scale(void) {
    double raw_scale = (double)sapp_dpi_scale();
    if (!isfinite(raw_scale) || raw_scale <= 0.0) {
        raw_scale = 0.0;
    }
    double xft_dpi = 0.0;
    Display *display = (Display *)sapp_x11_get_display();
    if (display && (raw_scale == 0.0 || raw_scale == 1.0)) {
        XrmInitialize();
        char *rms = XResourceManagerString(display);
        if (rms) {
            XrmDatabase db = XrmGetStringDatabase(rms);
            if (db) {
                char *type = NULL;
                XrmValue value;
                if (XrmGetResource(db, "Xft.dpi", "Xft.Dpi", &type, &value) &&
                    type && strcmp(type, "String") == 0 && value.addr) {
                    double dpi = atof(value.addr);
                    if (isfinite(dpi) && dpi > 0.0) {
                        xft_dpi = dpi;
                    }
                }
                XrmDestroyDatabase(db);
            }
        }
    }
    return witty_ui_x11_scale_resolve(raw_scale, xft_dpi, getenv("GDK_SCALE"));
}

#endif
