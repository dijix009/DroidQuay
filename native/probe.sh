#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .venv
export PATH="$PWD/.venv/bin:$PATH"
export PKG_CONFIG_PATH="$PWD/.venv/lib/pkgconfig"
plutil -lint native/FSInfo.plist native/FS.entitlements
cc -O2 -DDROIDQUAY_READ_ONLY -c bridge.c $(pkg-config --cflags-only-I libmtp) -o .venv/ReadBridge.o
common=(-parse-as-library -swift-version 6 -import-objc-header native/ReadBridge.h
        native/Volume.swift native/GalaxyFS.swift .venv/ReadBridge.o)
# Only link the extension executable. Do not embed or register the extension.
swiftc -application-extension "${common[@]}" native/Extension.swift $(pkg-config --libs libmtp) -o .venv/DroidQuayFS
if nm .venv/DroidQuayFS | grep -Eq 'upload_new|LIBMTP_(Send_|Delete_|Create_|Set_)'; then
    echo "Unexpected write symbol in read-only extension" >&2
    exit 1
fi
swiftc "${common[@]}" native/Probe.swift $(pkg-config --libs libmtp) -o .venv/probe
.venv/probe "$@"
