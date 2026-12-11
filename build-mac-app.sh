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
minimum="$(/usr/bin/plutil -extract LSMinimumSystemVersion raw MacApp/Info.plist)"
architectures=(arm64 x86_64)
if [[ -n "${FLOMO_ARCH:-}" ]]; then architectures=("$FLOMO_ARCH"); fi
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
binaries=()
for arch in "${architectures[@]}"; do
  binary="$build_dir/AppleNotesMigrator-$arch"
  swiftc -O -target "${arch}-apple-macosx${minimum}" -sdk "$sdk" \
    -module-cache-path "$PWD/work/swift-cache" -import-objc-header MacApp/Archive.h \
    -larchive MacApp/Core.swift MacApp/Markdown.swift MacApp/Notes.swift MacApp/AI.swift MacApp/NotesLibrary.swift MacApp/NotesManagement.swift MacApp/App.swift \
    -o "$binary"
  binaries+=("$binary")
done
executable="$app/Contents/MacOS/AppleNotesMigrator"
if (( ${#binaries[@]} == 1 )); then
  cp "${binaries[1]}" "$executable"
else
  xcrun lipo -create "${binaries[@]}" -output "$executable"
fi
xattr -r -d com.apple.FinderInfo "$app" 2>/dev/null || true
codesign --force --sign - --entitlements MacApp/Automation.entitlements "$app"
codesign --verify --strict "$app"
echo "$app"
