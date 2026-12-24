#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
case "$mode" in
  release) product=MoreScreens ;;
  debug) product=MoreScreensPreview ;;
  *) echo "Use scripts/build.sh [release|debug]" >&2; exit 64 ;;
esac
args=(-c "$mode")
if [[ "${UNIVERSAL:-0}" == 1 ]]; then args+=(--arch arm64 --arch x86_64); fi
swift build "${args[@]}"
bin="$(swift build "${args[@]}" --show-bin-path)"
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
framework="$app/Contents/Frameworks/Sparkle.framework"
rm -rf "$framework"
ditto "$bin/Sparkle.framework" "$framework"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
identity="${SIGN_IDENTITY:--}"
sign=(--force --sign "$identity")
if [[ "$identity" != "-" ]]; then
  sign+=(--options runtime)
  version="$framework/Versions/Current"
  for component in "$version"/XPCServices/*.xpc "$version/Autoupdate" "$version/Updater.app" "$framework"; do
    codesign "${sign[@]}" "$component"
  done
fi
codesign --force --options runtime --sign "$identity" "$app/Contents/Helpers/morescreens-mcp"
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"
