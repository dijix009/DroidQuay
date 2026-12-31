#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
export PATH="$PWD/.venv/bin:$PATH"
export PKG_CONFIG_PATH="$PWD/.venv/lib/pkgconfig"
cc -O2 -c bridge.c $(pkg-config --cflags libmtp) -o .venv/ReadBridge.o
swiftc -parse-as-library -swift-version 6 -import-objc-header native/ReadBridge.h native/Probe.swift .venv/ReadBridge.o $(pkg-config --libs libmtp) -o .venv/probe
.venv/probe "$@"
