#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .venv
export PATH="$PWD/.venv/bin:$PATH"
export PKG_CONFIG_PATH="$PWD/.venv/lib/pkgconfig"
mode=-DDROIDQUAY_READ_ONLY
if [[ "${DQ_TRIAL:-}" == 1 ]]; then mode=-DDQ_TRIAL; fi
cc -Wall -Werror -O2 "$mode" -c bridge.c $(pkg-config --cflags-only-I libmtp) -o .venv/ReadBridge.o
cc -Wall -Werror -O2 "$mode" -I/usr/local/include/fuse3 -c native/FuseBridge.c -o .venv/FuseBridge.o
swiftc "$mode" -O -parse-as-library -swift-version 6 -import-objc-header native/FuseBridge.h native/Volume.swift native/Fuse.swift native/Trial.swift .venv/ReadBridge.o .venv/FuseBridge.o -L/usr/local/lib -lfuse3 $(pkg-config --libs libmtp) -o .venv/GalaxyDrive
