#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
sdk="$(xcrun --show-sdk-path)"
app="${1:-$PWD/迁移至苹果备忘录.app}"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$PWD/work/swift-cache"
cp MacApp/Info.plist "$app/Contents/Info.plist"
cp THIRD_PARTY_LICENSE.txt "$app/Contents/Resources/THIRD_PARTY_LICENSE.txt"
cp MacApp/Assets/AppIcon.png "$app/Contents/Resources/BrandIcon.png"
swift -module-cache-path "$PWD/work/swift-cache" MacApp/DrawIcon.swift MacApp/Assets/AppIcon.png "$app/Contents/Resources/AppIcon-Mint.icns"
arch="${FLOMO_ARCH:-$(uname -m)}"
swiftc -O -target "${arch}-apple-macosx15.0" -sdk "$sdk" \
  -module-cache-path "$PWD/work/swift-cache" -import-objc-header MacApp/Archive.h \
  -larchive MacApp/Core.swift MacApp/Notes.swift MacApp/AI.swift MacApp/App.swift \
  -o "$app/Contents/MacOS/AppleNotesMigrator"
xattr -r -d com.apple.FinderInfo "$app" 2>/dev/null || true
codesign --force --sign - --entitlements MacApp/Automation.entitlements "$app"
codesign --verify --strict "$app"
echo "$app"
