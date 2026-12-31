#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
bash native/fuse-build.sh
app=.venv/local/DroidQuay.app
if [[ "${DQ_TRIAL:-}" == 1 ]]; then
    app=.venv/local/DroidQuayTrial.app
    mkdir -p "$app/Contents/Resources"
    grep -Eq '^DroidQuay-Test-[a-f0-9]{12}$' .venv/trial/name
    cp .venv/trial/name "$app/Contents/Resources/TrialFolder"
fi
mkdir -p "$app/Contents/MacOS"
swiftc -swift-version 6 -parse-as-library native/Menu.swift -o "$app/Contents/MacOS/DroidQuay"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DroidQuay</string>
<key>CFBundleIdentifier</key><string>org.droidquay.local</string>
<key>CFBundleName</key><string>DroidQuay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
if [[ "${DQ_TRIAL:-}" == 1 ]]; then
    plutil -replace CFBundleIdentifier -string org.droidquay.local.trial "$app/Contents/Info.plist"
fi
bin="$app/Contents/MacOS/GalaxyDrive"
libs="$app/Contents/Frameworks"
mkdir -p "$libs"
cp .venv/GalaxyDrive "$bin"
dependency() { otool -L "$1" | awk -v pattern="$2" '$1 ~ pattern {print $1; exit}'; }
mtp=$(dependency "$bin" '/libmtp[.][0-9]+[.]dylib$')
usb=$(dependency "$mtp" '/libusb-1[.]0[.][0-9]+[.]dylib$')
cp "$mtp" "$usb" "$libs/"
chmod u+w "$libs/"*.dylib
install_name_tool -change "$mtp" "@executable_path/../Frameworks/${mtp##*/}" "$bin"
install_name_tool -id "@rpath/${mtp##*/}" -change "$usb" "@loader_path/${usb##*/}" "$libs/${mtp##*/}"
install_name_tool -id "@rpath/${usb##*/}" "$libs/${usb##*/}"
for lib in "$libs/"*.dylib "$bin" "$app/Contents/MacOS/DroidQuay"; do codesign -fs - "$lib"; done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
