#!/bin/bash
# Run a separate, optimized copy of the actual macOS scene. This has its own
# bundle ID, preference domain and anonymous, nonpersistent cookie store.
set -euo pipefail
cd "$(dirname "$0")/.."
products="$1/Build/Products/Release"
mkdir -p "$2"
output="$(cd "$2" && pwd)"
bundle="$output/ExperienceCheck.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$products/BiliSwift.app/Contents/Resources/Assets.car" "$bundle/Contents/Resources/"
cp "$products/BiliSwift.app/Contents/Info.plist" "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.biliswift.experiencecheck" -c "Set :CFBundleName ExperienceCheck" -c "Set :CFBundleExecutable ExperienceCheck" "$bundle/Contents/Info.plist"
sources=()
while IFS= read -r file; do
  sources+=("$file")
done < <(find BiliSwiftApp -name '*.swift' ! -name 'BiliSwiftApp.swift')
xcrun swiftc -D BILI_TEST -O -whole-module-optimization -num-threads 8 -parse-as-library -swift-version 6 -target arm64-apple-macosx26.0 \
  -I "$products" "$products/BiliCore.o" "${sources[@]}" Tests/ExperienceSmoke.swift -o "$bundle/Contents/MacOS/ExperienceCheck"
codesign --force -s - --entitlements BiliSwiftApp/BiliSwift.entitlements "$bundle"
if [[ "${3:-}" != --build-only ]]; then
  log="$output/Experience.log"
  : > "$log"
  open -F -W --stderr "$log" --stdout "$output/Experience.out" "$bundle" --args -BiliTestMode "${3:-cards}"
  grep -E '^[0-9]+\.[0-9]+ ' "$log" || true
  grep -q ' DONE 0 failures' "$log"
fi
