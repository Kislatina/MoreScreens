#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/DisplayFixture.app
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
    <key>CFBundleExecutable</key><string>DisplayFixture</string>
    <key>CFBundleIdentifier</key><string>app.morescreens.testwindow</string>
    <key>CFBundleName</key><string>DisplayFixture</string>
    <key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc scripts/fixture.swift -o "$app/Contents/MacOS/DisplayFixture"
codesign --force --sign - "$app"
