#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash native/probe.sh
app="$PWD/.venv/DroidQuayFS.app"
ext="$app/Contents/Extensions/DroidQuayFS.appex"
libs="$app/Contents/Frameworks"
mkdir -p "$ext/Contents/MacOS" "$app/Contents/MacOS" "$libs"
swiftc -parse-as-library -swift-version 6 native/TestHost.swift -o "$app/Contents/MacOS/DroidQuayTest"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DroidQuayTest</string>
<key>CFBundleIdentifier</key><string>org.droidquay.fstest</string>
<key>CFBundleName</key><string>DroidQuayFS</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
cp native/FSInfo.plist "$ext/Contents/Info.plist"
bin="$ext/Contents/MacOS/DroidQuayFS"
cp .venv/DroidQuayFS "$bin"
dependency() { otool -L "$1" | awk -v pattern="$2" '$1 ~ pattern {print $1; exit}'; }
mtp=$(dependency "$bin" '/libmtp[.][0-9]+[.]dylib$')
usb=$(dependency "$mtp" '/libusb-1[.]0[.][0-9]+[.]dylib$')
cp "$mtp" "$usb" "$libs/"
chmod u+w "$libs/"*.dylib
install_name_tool -change "$mtp" "@executable_path/../../../../Frameworks/${mtp##*/}" "$bin"
install_name_tool -id "@rpath/${mtp##*/}" -change "$usb" "@loader_path/${usb##*/}" "$libs/${mtp##*/}"
install_name_tool -id "@rpath/${usb##*/}" "$libs/${usb##*/}"
for lib in "$libs/"*.dylib; do codesign -fs - "$lib"; done
codesign -fs - --entitlements native/FS.entitlements "$ext"
codesign -fs - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
