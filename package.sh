#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
swift build -c release --arch arm64 --sdk "$SDKROOT"
bin=$(swift build -c release --arch arm64 --sdk "$SDKROOT" --show-bin-path)
mkdir -p dist
work=$(mktemp -d "$PWD/.build/stage.XXXXXXXX")
app="$work/Kite.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
install -m 755 "$bin/Kite" "$app/Contents/MacOS/Kite"
cp Packaging/Info.plist "$app/Contents/"
cp -R Packaging/zh-Hans.lproj "$app/Contents/Resources/"
cp LICENSE Packaging/Sparkle-LICENSE.txt "$app/Contents/Resources/"
mkdir -p "$PWD/.build/Kite.iconset"
xcrun swiftc -sdk "$SDKROOT" -parse-as-library Sources/Kite/KiteMark.swift Packaging/Icon.swift -o .build/export-icon
.build/export-icon "$PWD/.build/Kite.iconset"
iconutil -c icns .build/Kite.iconset -o "$app/Contents/Resources/Kite.icns"
# Signed with the same certificate each time, or macOS takes every version for another app and asks for its permissions again.
chain="$HOME/Library/Keychains/kite-signing.keychain-db"
printf 'unlock-keychain -p "%s" "%s"\n' "$(security find-generic-password -s "Kite signing" -w)" "$chain" | security -i
seal() { codesign --force --sign Kite --keychain "$chain" "$@"; }
ditto "$bin/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
framework="$app/Contents/Frameworks/Sparkle.framework/Versions/Current"
# Only a sandboxed app needs these.
rm -rf "$framework/XPCServices" "$app/Contents/Frameworks/Sparkle.framework/XPCServices"
seal "$framework/Autoupdate"; seal "$framework/Updater.app"; seal "$app/Contents/Frameworks/Sparkle.framework"
seal --identifier app.kite.desktop "$app"
codesign --verify --strict --deep "$app"
ln -s /Applications "$work/Applications"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Packaging/Info.plist)
dmg="dist/Kite-$version-arm64.dmg"
hdiutil create -quiet -ov -format UDZO -volname Kite -srcfolder "$work" "$dmg"
# What the installed Kite reads to learn about this version.
build=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" Packaging/Info.plist)
feed=$(/usr/libexec/PlistBuddy -c "Print SUFeedURL" Packaging/Info.plist)
# Signed with another key, no installed Kite would ever take it.
[ "$(security find-generic-password -s "Kite updates" -w | swift Packaging/PublicKey.swift)" = "$(/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" Packaging/Info.plist)" ]
proof=$(security find-generic-password -s "Kite updates" -w | .build/artifacts/sparkle/Sparkle/bin/sign_update --ed-key-file - "$dmg")
cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Kite</title>
    <item>
      <title>$version</title>
      <sparkle:version>$build</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <enclosure url="${feed%/latest/*}/download/v$version/$(basename "$dmg")" type="application/octet-stream" $proof />
    </item>
  </channel>
</rss>
XML
echo "$PWD/$dmg"
