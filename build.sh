#!/bin/bash
# Builds Essay Studio.app (Apple Silicon + Intel) and packages it as a .dmg.
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Essay Studio.app"
SDK="$(xcrun --show-sdk-path)"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" dist

for arch in arm64 x86_64; do
  echo "Compiling ($arch)…"
  swiftc -O -parse-as-library -swift-version 5 -target "$arch-apple-macos14.0" -sdk "$SDK" \
    Sources/*.swift -o "build/EssayStudio-$arch"
done
lipo -create build/EssayStudio-arm64 build/EssayStudio-x86_64 -output "$APP/Contents/MacOS/EssayStudio"
cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "Drawing icon…"
swiftc -O -sdk "$SDK" scripts/make_icon.swift -o build/make_icon
build/make_icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

echo "Signing (ad-hoc)…"
codesign --force --deep --sign - "$APP"

echo "Packaging DMG…"
STAGE=build/dmg
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "dist/Essay Studio.dmg"
hdiutil create -volname "Essay Studio" -srcfolder "$STAGE" -ov -format UDZO "dist/Essay Studio.dmg" >/dev/null
echo "Done: dist/Essay Studio.dmg"
