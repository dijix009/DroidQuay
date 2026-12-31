#!/bin/bash
set -e
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v scrcpy >/dev/null || ! command -v adb >/dev/null; then
  echo 'Install with brew install scrcpy && brew install --cask android-platform-tools'
  exit 1
fi
exec scrcpy --select-usb
