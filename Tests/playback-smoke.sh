#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
products="$1/Build/Products/Release"
shift
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sources=()
while IFS= read -r file; do
  sources+=("$file")
done < <(find BiliSwiftApp -name '*.swift' ! -name 'BiliSwiftApp.swift')
xcrun swiftc -j 6 -parse-as-library -swift-version 6 -target arm64-apple-macosx26.0 \
  -I "$products" "$products/BiliCore.o" "${sources[@]}" Tests/PlaybackSmoke.swift -o "$work/check"
"$work/check" "$@"
