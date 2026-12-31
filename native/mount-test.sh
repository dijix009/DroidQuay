#!/bin/bash
# Mount an already approved FSKit extension as the current user.
set -euo pipefail
root="$HOME/Library/Application Support/DroidQuay/Galaxy"
mkdir -p "$root"
if [[ -L "$root" || -n "$(ls -A "$root")" ]] || mount | grep -F " on $root (" >/dev/null; then
    echo "Galaxy mount point is in use. Eject the existing volume first." >&2
    exit 1
fi
/sbin/mount -t droidquay -o rdonly,nosuid,nodev,noexec droidquay://galaxy/ "$root"
mount | grep -F " on $root (" | grep -F 'read-only' >/dev/null
open -a Finder "$root"
