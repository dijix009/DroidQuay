#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .venv
cc -Wall -Werror -c native/Fixture.c -o .venv/Fixture.o
swiftc -parse-as-library -swift-version 6 -import-objc-header native/ReadBridge.h \
  native/Volume.swift native/GalaxyFS.swift native/Fixture.swift .venv/Fixture.o -o .venv/Fixture
.venv/Fixture
fixture=$(mktemp -d .venv/TrialFixture.XXXXXX)
mkdir -p "$fixture/Contents/MacOS" "$fixture/Contents/Resources"
printf '%s' DroidQuay-Test-123456789abc > "$fixture/Contents/Resources/TrialFolder"
cc -Wall -Werror -c native/TrialFixture.c -o "$fixture/fixture.o"
swiftc -parse-as-library -swift-version 6 -DDQ_TRIAL -import-objc-header native/FuseBridge.h \
  native/Volume.swift native/Trial.swift native/TrialFixture.swift "$fixture/fixture.o" -o "$fixture/Contents/MacOS/Check"
"$fixture/Contents/MacOS/Check"
