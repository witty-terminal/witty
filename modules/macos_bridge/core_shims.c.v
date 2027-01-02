module macos_bridge

// Plain C shims for CoreFoundation/CoreText/CoreGraphics APIs whose signatures
// are awkward to express directly in V. AppKit/Objective-C runtime work lives in
// appkit.v and uses V's macOS message-send bridge.

$if macos || ios {
	#insert "@VMODROOT/modules/macos_bridge/core_shims.h"
}
