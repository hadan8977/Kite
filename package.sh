#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
swift build -c release --arch arm64 --sdk "$SDKROOT"
bin=$(swift build -c release --arch arm64 --sdk "$SDKROOT" --show-bin-path)
mkdir -p dist
work=$(mktemp -d "$PWD/.build/stage.XXXXXXXX")
app="$work/Kite.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/Kite" "$app/Contents/MacOS/Kite"
cp Packaging/Info.plist "$app/Contents/"
cp -R Packaging/zh-Hans.lproj "$app/Contents/Resources/"
mkdir -p "$PWD/.build/Kite.iconset"
xcrun swiftc -sdk "$SDKROOT" -parse-as-library Sources/Kite/KiteMark.swift Packaging/Icon.swift -o .build/export-icon
.build/export-icon "$PWD/.build/Kite.iconset"
iconutil -c icns .build/Kite.iconset -o "$app/Contents/Resources/Kite.icns"
codesign --force --sign - --identifier app.kite.desktop "$app"
codesign --verify --strict "$app"
ln -s /Applications "$work/Applications"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Packaging/Info.plist)
dmg="dist/Kite-$version-arm64.dmg"
hdiutil create -quiet -ov -format UDZO -volname Kite -srcfolder "$work" "$dmg"
echo "$PWD/$dmg"
