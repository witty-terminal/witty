module ui_runtime

#include "@VMODROOT/modules/apprt/ui_runtime/input_windows.h"

fn C.witty_win_scancode_from_vk(vk u32, lparam_hiword u32, mapped_vsc u32) int

fn test_witty_win_scancode_from_vk_preserves_hardware_scancode() {
	assert C.witty_win_scancode_from_vk(0x25, 0x014B, 0x99) == 0x14B
	assert C.witty_win_scancode_from_vk(0x25, 0x004B, 0x99) == 0x04B
}

fn test_witty_win_scancode_from_vk_sets_extended_bit_for_navigation_keys() {
	cases := [
		[u32(0x25), u32(0x004B), u32(0x14B)], // VK_LEFT
		[u32(0x27), u32(0x004D), u32(0x14D)], // VK_RIGHT
		[u32(0x26), u32(0x0048), u32(0x148)], // VK_UP
		[u32(0x28), u32(0x0050), u32(0x150)], // VK_DOWN
		[u32(0x24), u32(0x0047), u32(0x147)], // VK_HOME
		[u32(0x23), u32(0x004F), u32(0x14F)], // VK_END
		[u32(0x21), u32(0x0049), u32(0x149)], // VK_PRIOR
		[u32(0x22), u32(0x0051), u32(0x151)], // VK_NEXT
		[u32(0x2D), u32(0x0052), u32(0x152)], // VK_INSERT
		[u32(0x2E), u32(0x0053), u32(0x153)], // VK_DELETE
		[u32(0x6F), u32(0x0035), u32(0x135)], // VK_DIVIDE
		[u32(0x90), u32(0x0045), u32(0x145)], // VK_NUMLOCK
		[u32(0x2C), u32(0x0037), u32(0x137)], // VK_SNAPSHOT
		[u32(0xA3), u32(0xE01D), u32(0x11D)], // VK_RCONTROL
		[u32(0xA5), u32(0xE038), u32(0x138)], // VK_RMENU
		[u32(0x5B), u32(0x005B), u32(0x15B)], // VK_LWIN
		[u32(0x5C), u32(0x005C), u32(0x15C)], // VK_RWIN
		[u32(0x5D), u32(0x005D), u32(0x15D)], // VK_APPS
	]
	for c in cases {
		assert C.witty_win_scancode_from_vk(c[0], 0, c[1]) == int(c[2])
	}
}

fn test_witty_win_scancode_from_vk_handles_pause_enter_and_unmapped() {
	assert C.witty_win_scancode_from_vk(0x13, 0, 0xE11D) == 0x045
	assert C.witty_win_scancode_from_vk(0x0D, 0, 0x001C) == 0x01C
	assert C.witty_win_scancode_from_vk(0x0D, 0x0100, 0x001C) == 0x11C
	assert C.witty_win_scancode_from_vk(0x08, 0, 0x000E) == 0x00E
	assert C.witty_win_scancode_from_vk(0xFF, 0, 0) == 0
	assert C.witty_win_scancode_from_vk(0xFF, 0x0100, 0) == 0x100
}
