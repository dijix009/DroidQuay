#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app=.venv/DroidQuay.app
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 6 -parse-as-library native/Menu.swift -o "$app/Contents/MacOS/DroidQuay"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DroidQuay</string>
<key>CFBundleIdentifier</key><string>org.droidquay.dev</string>
<key>CFBundleName</key><string>DroidQuay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$app"
