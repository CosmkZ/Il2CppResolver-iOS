#!/bin/bash
# Build the injectable arm64 dylib without Theos.
#
# Modes:
#   catalyst (default)  Mac Catalyst dylib for PlayCover 4.x
#                       -> <out>/Il2CppDumper.dylib   (LC_BUILD_VERSION platform 6)
#   ios                 iOS device dylib (jailbreak / TrollFools / ESign)
#                       -> <out>/Il2CppDumper_iOS.dylib (platform 2)
#   both                build both variants
#
# Usage:
#   ./scripts/build_dylib.sh [catalyst|ios|both] [output_dir]
#   MIN_IOS=15.0 ./scripts/build_dylib.sh
#
# Requirements on macOS:
#   * Xcode installed at /Applications/Xcode.app (or DEVELOPER_DIR set)
#   * clang++ and otool from Xcode
#   * codesign (bundled with macOS)
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

MODE="${1:-catalyst}"
case "$MODE" in
    catalyst|ios|both) shift || true ;;
    *) echo "usage: $0 [catalyst|ios|both] [output_dir]" >&2; exit 2 ;;
esac
OUT_DIR="${1:-$ROOT/dist}"
mkdir -p "$OUT_DIR"

MIN_IOS="${MIN_IOS:-14.0}"
ARCH="${ARCH:-arm64}"
XCODE_DEV="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

SOURCES=(
    Loader.mm
    Resolver.mm
    Dumping/DumpSDK.mm
    Runtime/Class.mm
    Math/Math.mm
    Unity/Camera.mm
    Unity/Component.mm
    Unity/GameObject.mm
    Unity/Object.mm
    Unity/Transform.mm
)

COMMON_FLAGS=(
    -std=c++20 -fobjc-arc -O2 -dynamiclib
    -Wl,-no_fixup_chains
    -install_name "@executable_path/Frameworks/Il2CppDumper.dylib"
    -framework Foundation -framework UIKit
    -Wno-deprecated-declarations -Wno-unused-function -Wno-unused-variable
    -Wno-unused-parameter -Wno-missing-field-initializers
    -I"$ROOT"
)

# ---- SDK lookup -----------------------------------------------------------
IOS_SDK="${IOS_SDK_PATH:-${THEOS_SDK_PATH:-}}"
if [ -z "$IOS_SDK" ] && [ -d "$XCODE_DEV" ]; then
    IOS_SDK="$(DEVELOPER_DIR="$XCODE_DEV" xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
fi
if [ -z "$IOS_SDK" ] || [ ! -d "$IOS_SDK" ]; then
    for Candidate in "$HOME/theos/sdks"/iPhoneOS*.sdk "${THEOS:-}/sdks"/iPhoneOS*.sdk; do
        if [ -d "$Candidate" ]; then IOS_SDK="$Candidate"; break; fi
    done
fi

MAC_SDK="$(DEVELOPER_DIR="$XCODE_DEV" xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
if [ -z "$MAC_SDK" ] || [ ! -d "$MAC_SDK" ]; then
    MAC_SDK="$(ls -d /Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX*.sdk 2>/dev/null | tail -1 || true)"
fi

# ---- helpers --------------------------------------------------------------
sign_and_report() {
    local Out="$1" ExpectedPlatform="$2" Label="$3"

    /usr/bin/codesign --force --sign - "$Out" >/dev/null
    echo "[build] $Label: $Out"
    file "$Out"
    otool -l "$Out" | grep -A5 "LC_BUILD_VERSION" | head -8
    otool -L "$Out" | sed -n '1,10p'
    shasum -a 256 "$Out" | tee "$Out.sha256"

    local ActualPlatform
    ActualPlatform="$(otool -l "$Out" | awk '/LC_BUILD_VERSION/{f=1} f && /platform/{print $2; exit}')"
    if [ "$ActualPlatform" != "$ExpectedPlatform" ]; then
        echo "error: expected LC_BUILD_VERSION platform $ExpectedPlatform, got '$ActualPlatform'" >&2
        exit 1
    fi
    if ! /usr/bin/codesign --verify "$Out" 2>/dev/null; then
        echo "error: codesign verification failed for $Out" >&2
        exit 1
    fi
}

build_catalyst() {
    local Out="$OUT_DIR/Il2CppDumper.dylib"
    if [ -z "$MAC_SDK" ] || [ ! -d "$MAC_SDK/System/iOSSupport/System/Library/Frameworks" ]; then
        echo "error: macOS SDK with Mac Catalyst support (System/iOSSupport) not found." >&2
        exit 1
    fi
    local IFW="$MAC_SDK/System/iOSSupport/System/Library/Frameworks"
    echo "[build] Catalyst: target=$ARCH-apple-ios$MIN_IOS-macabi"
    echo "[build] Catalyst: SDK=$MAC_SDK"
    clang++ \
        -target "$ARCH-apple-ios$MIN_IOS-macabi" \
        -isysroot "$MAC_SDK" \
        -iframework "$IFW" -F"$IFW" \
        -L"$MAC_SDK/System/iOSSupport/usr/lib" \
        "${COMMON_FLAGS[@]}" \
        "${SOURCES[@]}" \
        -o "$Out"
    sign_and_report "$Out" "6" "Mac Catalyst dylib"
}

build_ios() {
    local Out="$OUT_DIR/Il2CppDumper_iOS.dylib"
    if [ -z "$IOS_SDK" ] || [ ! -d "$IOS_SDK" ]; then
        echo "error: no iPhoneOS SDK found. Set IOS_SDK_PATH or install Xcode." >&2
        exit 1
    fi
    echo "[build] iOS: target=$ARCH-apple-ios$MIN_IOS"
    echo "[build] iOS: SDK=$IOS_SDK"
    clang++ \
        -target "$ARCH-apple-ios$MIN_IOS" \
        -isysroot "$IOS_SDK" \
        "${COMMON_FLAGS[@]}" \
        "${SOURCES[@]}" \
        -o "$Out"
    sign_and_report "$Out" "2" "iOS dylib"
}

case "$MODE" in
    catalyst) build_catalyst ;;
    ios)      build_ios ;;
    both)     build_catalyst; build_ios ;;
esac
