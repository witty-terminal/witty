#ifndef WITTY_SW_WAYLAND_LAYER_SHELL_REMAP_H
#define WITTY_SW_WAYLAND_LAYER_SHELL_REMAP_H

/* Remap generated zwlr_layer_shell_v1 interface symbols to avoid static-link
 * collisions and keep this header independent of witty_proto_remap.h. */
#define zwlr_layer_shell_v1_interface witty_sw_zwlr_layer_shell_v1_interface
#define zwlr_layer_surface_v1_interface witty_sw_zwlr_layer_surface_v1_interface

#endif
