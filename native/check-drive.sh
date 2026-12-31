#!/bin/bash
# Non-mutating verification of an already mounted development build.
set -euo pipefail
app="${1:-$HOME/Applications/DroidQuay.app}"
bin="$app/Contents/MacOS/GalaxyDrive"
codesign --verify --strict --deep "$app"
symbols=$(nm "$bin")
if grep -Eq 'upload_new|LIBMTP_(Send_|Delete_|Create_|Set_)' <<< "$symbols"; then
    echo "Unexpected MTP write symbol" >&2
    exit 1
fi
root="$HOME/Library/Application Support/DroidQuay/Galaxy"
line=$(mount | grep -F " on $root (macfuse,")
for flag in local read-only fskit; do
    grep -Eq "[ ,]$flag[,)]" <<< "$line"
done
swift - <<'SWIFT'
import Foundation
let root = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/DroidQuay/Galaxy")
let values = try root.resourceValues(forKeys: [.volumeNameKey, .volumeIsLocalKey,
    .volumeIsReadOnlyKey, .volumeIsBrowsableKey, .volumeIsEjectableKey])
guard values.volumeName == "Galaxy", values.volumeIsLocal == true,
      values.volumeIsReadOnly == true, values.volumeIsBrowsable == true,
      values.volumeIsEjectable == true else { exit(1) }
print("Galaxy is local, browsable, ejectable and read-only via FSKit.")
SWIFT
