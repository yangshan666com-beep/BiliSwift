#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
products="$1/Build/Products/Release"
dir=$(mktemp -d)
trap '/usr/bin/trash "$dir"' EXIT
bundle="$dir/AccountSmoke.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$products/BiliSwift.app/Contents/Resources/Assets.car" "$bundle/Contents/Resources/"
cp "$products/BiliSwift.app/Contents/Info.plist" "$bundle/Contents/"
sources=()
while IFS= read -r file; do sources+=("$file"); done < <(find BiliSwiftApp -name '*.swift' ! -name 'BiliSwiftApp.swift')
xcrun swiftc -D BILI_ACCOUNT_TEST -j 6 -parse-as-library -swift-version 6 -target arm64-apple-macosx26.0 \
    -I "$products" "$products/BiliCore.o" "${sources[@]}" Tests/AccountSmoke.swift -o "$bundle/Contents/MacOS/BiliSwift"
codesign --force -s - --entitlements BiliSwiftApp/BiliSwift.entitlements "$bundle"
"$bundle/Contents/MacOS/BiliSwift"
