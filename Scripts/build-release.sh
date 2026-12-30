#!/bin/bash
# Build exactly one local arm64 release. Use an explicit DerivedData path to
# retain the intermediate products for the separate smoke-test targets.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 ]]; then echo "Usage: $0 [DerivedData directory]" >&2; exit 2; fi
mkdir -p Build
work="$(mktemp -d "$PWD/Build/.stage.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
derived="$work/DerivedData"
if [[ $# -eq 1 ]]; then
  mkdir -p "$1"
  derived="$(cd "$1" && pwd)"
fi
xcodebuild -project BiliSwift.xcodeproj -scheme BiliSwift -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build
src="$derived/Build/Products/Release/BiliSwift.app"
stage="$work/BiliSwift.app"
dest="$PWD/Build/BiliSwift.app"
if [[ -L "$dest" || ( -e "$dest" && ! -f "$dest/Contents/MacOS/BiliSwift" ) ]]; then
  echo "Unexpected output at $dest" >&2; exit 1
fi
ditto "$src" "$stage"
[[ "$(lipo -archs "$stage/Contents/MacOS/BiliSwift")" == arm64 ]]
codesign --verify --deep --strict --verbose=2 "$stage"
if [[ -e "$dest" ]]; then
  # Keep the old bundle intact until the replacement is ready.
  xcrun swift -e 'import Darwin
    let args = CommandLine.arguments
    if renamex_np(args[1], args[2], UInt32(RENAME_SWAP)) != 0 { perror("swap"); exit(1) }' "$stage" "$dest"
else
  mv "$stage" "$dest"
fi
echo "Release $dest"
shasum -a 256 "$dest/Contents/MacOS/BiliSwift"
