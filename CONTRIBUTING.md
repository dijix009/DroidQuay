# Contributing

Run the README tests with a synthetic fixture. Include OS version, test scope
and failure behavior in pull requests. Exclude credentials, device IDs,
session URLs, file listings and personal data.

For a vendor, add a Profile to profiles.py and register its verified numeric
USB vendor ID in VENDORS. For example, Samsung uses
`Profile("Galaxy", screenshots="DCIM/Screenshots")`. Use a URL-safe name.
Folder hints must never restrict browsing. Preserve the generic fallback.

For a transport implement children(node) returning a mapping of Unicode names
to immutable Node values and read(node, offset, count) returning at most count
bytes. Node() is the virtual root. Keep storage and object IDs stable within
a session. Raise OSError on transport failure. See Fixture in test_mount.py.
Pass the transport to application(transport, prefix) with a fresh secret path.
Keep USB calls serialized and isolate optional continuity services from DAV.
