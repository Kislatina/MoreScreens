#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
case "$mode" in
  release) product=MoreScreens ;;
  debug) product=MoreScreensPreview ;;
  *) echo "Use scripts/build.sh [release|debug]" >&2; exit 64 ;;
esac
swift build -c "$mode"
bin="$(swift build -c "$mode" --show-bin-path)"
app="$PWD/dist/$product.app"
mkdir -p "$app/Contents/"{MacOS,Helpers,Resources,Library/LaunchAgents}
cp Resources/Info.plist "$app/Contents/"
if [[ "$mode" == debug ]]; then
  plutil -replace CFBundleIdentifier -string app.morescreens.preview "$app/Contents/Info.plist"
else
  cp Resources/app.morescreens.login.plist "$app/Contents/Library/LaunchAgents/"
fi
if [[ -f scripts/icon.swift ]]; then
  if [[ ! -e .build/AppIcon.icns || scripts/icon.swift -nt .build/AppIcon.icns ]]; then
    swift scripts/icon.swift
    iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
  fi
  cp .build/AppIcon.icns "$app/Contents/Resources/"
fi
cp "$bin/MoreScreens" "$app/Contents/MacOS/"
cp "$bin/morescreens-mcp" "$app/Contents/Helpers/"
identity="${SIGN_IDENTITY:--}"
codesign --force --options runtime --sign "$identity" "$app/Contents/Helpers/morescreens-mcp"
codesign --force --options runtime --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
