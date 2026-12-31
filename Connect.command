#!/bin/bash
set -eo pipefail
cd "$(dirname "$0")"
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if [[ -x .venv/bin/pkg-config && -d .venv/lib/pkgconfig ]]; then
  export PATH="$PWD/.venv/bin:$PATH"
  export PKG_CONFIG_PATH="$PWD/.venv/lib/pkgconfig"
elif ! command -v brew >/dev/null; then
  echo 'Install Homebrew from https://brew.sh first.'
  exit 1
elif ! command -v pkg-config >/dev/null || ! pkg-config --exists libmtp || ! brew list --versions python >/dev/null; then
  echo 'Installing Python, libmtp and pkg-config via Homebrew'
  brew install python libmtp pkgconf
fi
if [[ ! -x .venv/bin/python ]]; then
  "$(brew --prefix)/bin/python3" -m venv .venv
fi
if [[ ! -f .venv/installed || requirements.txt -nt .venv/installed ]]; then
  .venv/bin/python -m pip install -r requirements.txt
  touch .venv/installed
fi
sh build.sh
if [[ "${1:-}" == "--galaxy" ]]; then
  shift
  exec .venv/bin/python galaxy.py "$@"
fi
exec .venv/bin/python quay.py "$@"
