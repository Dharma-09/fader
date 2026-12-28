#!/usr/bin/env bash
# Build Fader.app (Apple silicon only) and a .dmg into ./dist. Run on macOS with Xcode or the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=Fader
VERSION="${VERSION:-$(cat VERSION)}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/$APP"

rm -rf dist && mkdir -p "dist/$APP.app/Contents/MacOS" "dist/$APP.app/Contents/Resources"
cp "$BIN" "dist/$APP.app/Contents/MacOS/$APP"
# Leftover symbols can be most of the program and only help a debugger; the full copy stays in .build.
strip -rSTx "dist/$APP.app/Contents/MacOS/$APP"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "dist/$APP.app/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "dist/$APP.app/Contents/Resources/" || true

# Ad-hoc signature, so macOS can remember the audio and automation permissions. Set SIGN_ID to sign with a Developer ID.
# Stamp the binary with the macOS 26 SDK. swift build stamps the oldest macOS the app runs on, and macOS then draws the
# old, smaller close, minimise and zoom buttons. The oldest macOS it runs on stays as it was.
EXE_PATH="dist/$APP.app/Contents/MacOS/$APP"
MIN_OS="$(vtool -show-build "$EXE_PATH" | awk '/minos/ && !n++ { print $2 }')"
vtool -set-build-version macos "$MIN_OS" 26.0 -replace -output "$EXE_PATH.stamped" "$EXE_PATH" 2>/dev/null
chmod +x "$EXE_PATH.stamped"; mv "$EXE_PATH.stamped" "$EXE_PATH"
codesign --force --deep --options runtime --entitlements Resources/Fader.entitlements --sign "${SIGN_ID:--}" "dist/$APP.app"

hdiutil create -volname "$APP" -srcfolder "dist/$APP.app" -ov -format UDZO "dist/$APP-$VERSION.dmg" >/dev/null
echo "Built dist/$APP.app and dist/$APP-$VERSION.dmg"
