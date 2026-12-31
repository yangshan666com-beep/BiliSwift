#!/bin/bash
# Private UI regression with anonymous playback. No mouse injection or screen-wide capture.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -lt 2 || $# -gt 3 || ! -d "$1/Build/Products/Release/BiliSwift.app" || "${3:-windows}" != "windows" && "${3:-windows}" != "interface" ]]; then
  echo "Usage: bash Tests/record-experience.sh /path/to/DerivedData /new/output/directory [windows|interface]" >&2
  exit 2
fi
if [[ -e "$2" ]]; then echo "Choose a new capture directory" >&2; exit 2; fi
desktop_ready() {
  xcrun swift -e 'import CoreGraphics
    import Darwin
    let flags = CGSessionCopyCurrentDictionary() as? [String:Any]
    guard flags?["CGSSessionScreenIsLocked"] as? Bool != true,
          CGDisplayIsActive(CGMainDisplayID()) != 0, CGDisplayIsAsleep(CGMainDisplayID()) == 0
    else { print("An awake, unlocked desktop is required."); exit(2) }'
}
desktop_ready
derived="$(cd "$1" && pwd)"
mkdir -p "$2"
output="$(cd "$2" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
bash Tests/experience-smoke.sh "$derived" "$work" --build-only
xcrun swiftc -parse-as-library -swift-version 6 -target arm64-apple-macosx26.0 \
  Tests/CaptureExperience.swift -o "$work/record"
status=0
capture() {
  desktop_ready
  local base="$output/$1" recorder
  "$work/record" "$base.mov" "$3" >"$base.csv" 2>"$base.rec" &
  recorder=$!
  /usr/bin/open -F -W --stdout "$work/$1.out" --stderr "$work/$1.log" \
    "$work/ExperienceCheck.app" --args -BiliTestMode "$2" || status=1
  wait "$recorder" || status=1
  # Retain only the event stream, never framework output or CDN query strings.
  awk '/^[0-9]+[.][0-9]+ / && !/https?:|Cookie:|SESSDATA=|bili_jct=/' "$work/$1.log" >"$base.log"
  grep -E ' (DONE |FAIL |SKIP )' "$base.log" || true
  tail -n 1 "$base.rec"
  if [[ ! -s "$base.mov" ]] || ! grep -q ' DONE 0 failures' "$base.log" ||
       grep -q ' SKIP ' "$base.log"; then status=1; fi
}
echo "Keep the test window in front and leave the pointer still during full screen."
if [[ "${3:-windows}" == interface ]]; then
  capture Hover home 18
  capture Pink reactions 18
  capture Browse discovery 30
  capture Wheel wheel 44
  capture Footer sidebarcheck 14
  capture Screenings events 32
  capture Lookups lookups 24
  capture Folders folders 29
  capture Native samples 38
else
  capture GeometryScreen geometry 36
  capture Paused edge 26
  capture Segments tabs 26
  capture Trail history 50
  capture SpaceScreen full 42
  capture Green green 22
fi
echo "Recordings and timed events saved in $output"
exit "$status"
