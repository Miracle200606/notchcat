#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/NotchCat.app"
MACOS_DIR="$APP_BUNDLE/Contents/MacOS"
INSTALL_DEST="/Applications/NotchCat.app"
SDK_PATH=$(xcrun --show-sdk-path)

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR"

echo "Compiling NotchCat (arm64, macOS 15.0+)..."
swiftc -O \
    -target arm64-apple-macos15.0 \
    -sdk "$SDK_PATH" \
    -framework AppKit \
    -framework CFNetwork \
    "$ROOT_DIR"/Sources/NotchCat/*.swift \
    -o "$MACOS_DIR/NotchCat"

echo "Compiling notchcat-hook (arm64, macOS 15.0+)..."
clang -O2 \
    -arch arm64 \
    -mmacosx-version-min=15.0 \
    -fstack-protector-strong -D_FORTIFY_SOURCE=2 \
    -Wall -Wextra -Werror \
    "$ROOT_DIR/Sources/Hook/notchcat-hook.c" \
    -o "$MACOS_DIR/notchcat-hook"

cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    mkdir -p "$APP_BUNDLE/Contents/Resources"
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
if [ -d "$ROOT_DIR/Resources/sounds" ] && ls "$ROOT_DIR"/Resources/sounds/*.wav >/dev/null 2>&1; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/sounds"
    cp "$ROOT_DIR"/Resources/sounds/*.wav "$APP_BUNDLE/Contents/Resources/sounds/"
fi
if [ -d "$ROOT_DIR/Resources/fonts" ] && ls "$ROOT_DIR"/Resources/fonts/*.ttf >/dev/null 2>&1; then
    mkdir -p "$APP_BUNDLE/Contents/Resources/fonts"
    cp "$ROOT_DIR"/Resources/fonts/*.ttf "$APP_BUNDLE/Contents/Resources/fonts/"
    if [ -f "$ROOT_DIR/Resources/fonts/OFL-fusion-pixel.txt" ]; then
        cp "$ROOT_DIR/Resources/fonts/OFL-fusion-pixel.txt" "$APP_BUNDLE/Contents/Resources/fonts/"
    fi
fi
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

echo "Signing bundle (ad-hoc, inner-to-outer)..."
codesign --force --sign - "$MACOS_DIR/notchcat-hook"
codesign --force --sign - "$APP_BUNDLE"

if [ "${1:-}" = "--install" ]; then
    echo "Installing to $INSTALL_DEST..."
    if pgrep -x NotchCat >/dev/null 2>&1; then
        osascript -e 'tell application id "local.miracle200606.NotchCat" to quit' >/dev/null 2>&1 || true
        sleep 0.5
        if pgrep -x NotchCat >/dev/null 2>&1; then
            pkill -x NotchCat >/dev/null 2>&1 || true
            sleep 0.3
        fi
    fi
    STAGING="/Applications/.NotchCat.app.staging.$$"
    rm -rf "$STAGING"
    ditto "$APP_BUNDLE" "$STAGING"
    rm -rf "$INSTALL_DEST"
    mv "$STAGING" "$INSTALL_DEST"
    echo "Installed: $INSTALL_DEST"
else
    echo "Built: $APP_BUNDLE"
fi
