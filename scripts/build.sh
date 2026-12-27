#!/bin/bash
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=14.0
umask 077
cd "$(dirname "$0")/.."
mkdir -p build
work="$(mktemp -d "$PWD/build/work.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
common=(-swift-version 5 -warnings-as-errors -module-cache-path "$PWD/build/modules")
standard=0
if [[ "$#" -gt 0 && "$1" == "--standard-f3" ]]; then
  standard=1
  common+=(-D STANDARD_F3)
  shift
fi
sources=()
guided=0
if [[ "$#" -gt 0 && "$1" == "--with-setup" && $standard == 1 ]]; then
  common+=(-D GUIDED_SETUP)
  sources+=("Setup/GuidedSetup.swift")
  guided=1
  shift
fi
for f in Source/*.swift; do
  if [[ "$f" != Source/main.swift ]]; then sources+=("$f"); fi
done
xcrun swiftc -D TEST_HID "${common[@]}" "${sources[@]}" Tests/main.swift -o "$work/tests"
"$work/tests"
if [[ "$#" -eq 1 && "$1" == "--test" ]]; then exit 0; fi
if [[ "$#" -ne 0 ]]; then echo "Usage: scripts/build.sh [--standard-f3 [--with-setup]] [--test]" >&2; exit 64; fi
app="$work/ND01 Workspaces.app"
output="$PWD/build/ND01 Workspaces.app"
if [[ -e "$output" ]]; then
  echo "Move the previous build out of build/ before building again." >&2
  exit 1
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/AppIcon.iconset"
cp Source/Info.plist "$app/Contents/Info.plist"
if [[ $guided == 1 ]]; then
  /usr/bin/plutil -replace NSAccessibilityUsageDescription -string \
    'Guide six-desktop setup in Mission Control and System Settings, check the route and switch desktops with F3 or Shift-F3.' "$app/Contents/Info.plist"
  /usr/bin/plutil -replace CFBundleShortVersionString -string '0.2.4' "$app/Contents/Info.plist"
  /usr/bin/plutil -replace CFBundleVersion -string '4' "$app/Contents/Info.plist"
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
xcrun swiftc "${common[@]}" Tests/Icon.swift -o "$work/icon"
"$work/icon" "$work/AppIcon.iconset"
/usr/bin/iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
if [[ $guided == 1 ]]; then
  xcrun swiftc "${common[@]}" -O Setup/GuidedSetup.swift Source/*.swift -o "$app/Contents/MacOS/ND01Workspaces"
else
  xcrun swiftc "${common[@]}" -O Source/*.swift -o "$app/Contents/MacOS/ND01Workspaces"
fi
/usr/bin/codesign --sign - --force --timestamp=none --options runtime --identifier local.nd01.workspaces.pro "$app"
/usr/bin/codesign --verify --strict --deep "$app"
mv "$app" "$output"
printf 'Verified %s\n' "$output"
