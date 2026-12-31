#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .venv
cc -Wall -Werror -c native/Fixture.c -o .venv/Fixture.o
swiftc -parse-as-library -swift-version 6 -import-objc-header native/ReadBridge.h \
  native/Volume.swift native/GalaxyFS.swift native/Fixture.swift .venv/Fixture.o -o .venv/Fixture
.venv/Fixture
