#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/light-build.XXXXXXXX")"
OPTIONS=(-module-cache-path "${TMPDIR:-/tmp}/LightMacModuleCache" -target arm64-apple-macosx14.0 -swift-version 5)
swiftc "${OPTIONS[@]}" Sources/{Models,Scan,FileScan,FileDates,Trash,PulseModels,PulseSample,PulseQuit}.swift Tests/*.swift -o "$TEMP/checks"
"$TEMP/checks"
if [[ "${1:-}" == "test" ]]; then exit 0; fi
if [[ "${1:-}" == "icon" ]]; then
  mkdir -p "$TEMP/MacCare.iconset"
  swiftc "${OPTIONS[@]}" BuildTools/Icon.swift -o "$TEMP/icon"
  "$TEMP/icon" "$TEMP/MacCare.iconset"
  iconutil --convert icns "$TEMP/MacCare.iconset" -o "BuildTools/MacCare.icns"
fi
APP="$TEMP/轻理.app"
mkdir -p "$APP/Contents/"{MacOS,Resources}
cp BuildTools/MacCare.icns "$APP/Contents/Resources/MacCare.icns"
cp BuildTools/Info.plist "$APP/Contents/"
plutil -lint "$APP/Contents/Info.plist"
swiftc "${OPTIONS[@]}" -O -whole-module-optimization Sources/*.swift -o "$APP/Contents/MacOS/MacCare"
codesign --force --sign - --identifier local.maccare.qingli "$APP"
codesign --verify --strict "$APP"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' BuildTools/Info.plist)"
OUT="dist/$VERSION"
mkdir -p "$OUT"
if [[ -e "$OUT/轻理.app" ]]; then
  mv "$OUT/轻理.app" "$TEMP/previous.app"
fi
ditto "$APP" "$OUT/轻理.app"
codesign --verify --strict "$OUT/轻理.app"
ditto -c -k --keepParent --sequesterRsrc "$OUT/轻理.app" "$TEMP/轻理.zip"
mv "$TEMP/轻理.zip" "$OUT/轻理.zip"
echo "Built $PWD/$OUT/轻理.app"
