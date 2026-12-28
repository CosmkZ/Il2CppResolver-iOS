# Theos build for the standalone Il2CppResolver SDK dumper.
#
#   export THEOS=/opt/theos
#   make package
#
# This builds Il2CppDumper.dylib and injects it into every UIKit app via
# Il2CppDumper.plist. Loader.mm waits for an IL2CPP runtime and skips apps that
# do not host one. To restrict it to a single game, replace the Bundles entry
# in Il2CppDumper.plist with the target app's bundle identifier.
#
# If you only want the dumper inside an existing tweak/mod-menu project, add
# `Dumping/DumpSDK.mm` to that project's FILES and call Il2CppResolver::Init()
# followed by Il2CppResolver::DumpSDK() (see README.md).

TARGET := iphone:clang:latest:15.0
ARCHS := arm64 arm64e
INSTALL_TARGET_PROCESSES := SpringBoard

# Include the iOS SDK bundled with full Xcode in Theos's SDK search path.
# This avoids using an outdated SDK from $THEOS/sdks (e.g. iPhoneOS16.5.sdk,
# which fails to build with newer clang module maps). Ignored on non-macOS
# hosts and when THEOS_PLATFORM_SDK_ROOT is already set.
ifneq ($(wildcard /Applications/Xcode.app/Contents/Developer),)
THEOS_PLATFORM_SDK_ROOT ?= /Applications/Xcode.app/Contents/Developer
endif

include $(THEOS)/makefiles/common.mk

TWEAK_NAME := Il2CppDumper

Il2CppDumper_FILES := Loader.mm \
	Resolver.mm \
	Dumping/DumpSDK.mm \
	Runtime/Class.mm \
	Math/Math.mm \
	Unity/Camera.mm \
	Unity/Component.mm \
	Unity/GameObject.mm \
	Unity/Object.mm \
	Unity/Transform.mm

Il2CppDumper_CFLAGS := -std=c++20 -fobjc-arc \
	-Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable -Wno-unused-parameter
Il2CppDumper_FRAMEWORKS := Foundation UIKit

include $(THEOS_MAKE_PATH)/tweak.mk
