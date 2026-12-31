# DroidQuay

Browse an Android phone in macOS Finder over USB. Open folders, preview files
and drag copies onto your Mac. Read-only by default. Early prototype targeting Galaxy S25
Ultra. Read-only Galaxy USB mounting and copy tests passed. No phone app, root, cloud
account or USB debugging required for files.

## First connection

1. Install [Homebrew](https://brew.sh) and Apple's command line tools if
   prompted. Unzip DroidQuay into a writable folder and review the scripts.
2. Close OpenMTP, Smart Switch and other phone transfer apps. Connect one
   unlocked phone with a USB data cable. Tap the USB notification, select
   **Transferring files / Android Auto** and allow access to phone data.
3. Double-click **Connect.command**. If the unsigned launcher is blocked,
   review the source and run `bash Connect.command` in Terminal from this
   folder. First launch installs Python, libmtp and pkgconf via Homebrew as
   needed and Python packages in a local virtual environment.
4. Keep Terminal open. If Finder asks, choose Guest. If automatic mounting
   fails, press Command-K in Finder and paste the printed HTTP address.
   Choose the phone's internal storage, then DCIM → Camera.
5. Eject the volume in Finder, then press Control-C in Terminal before
   unplugging. Relaunch after disconnecting or changing USB mode.

Only shared storage exposed by Android MTP is visible. Secure Folder and
private app data are excluded. Directory entries refresh after eight seconds
plus Finder caching. Devices need MTP partial reads. Finder may report errors
when attempting to write metadata. Rename, delete, and automatic
launch on cable insertion are future work.

## Optional screen mirroring and control

Install [scrcpy](https://github.com/Genymobile/scrcpy) with
`brew install scrcpy && brew install --cask android-platform-tools`.
Enable Developer options and USB debugging on your phone, run
**Mirror.command** and approve only your trusted Mac's debugging prompt.
Retry after authorization if needed. Debugging grants extensive access.
Disable it and revoke debugging authorizations when finished. Samsung security
settings may block debugging. File browsing works independently.

## Architecture and privacy

Finder connects to [WsgiDAV](https://github.com/mar10/wsgidav) on IPv4
loopback with a fresh random URL per run. Treat that URL like a password.
Local processes with the URL can read shared storage. Finder may retain
recent servers, thumbnails and local copies. No network sharing is required.
The C adapter links to separately installed [libmtp](https://github.com/libmtp/libmtp)
and fetches requested byte ranges. One worker serializes USB access.
Only the optional Galaxy trial enables new file uploads.

Add a vendor ID and Profile in profiles.py. Profiles currently determine the
volume URL name and printed folder hints. Samsung uses USB ID 04e8.
Actual screenshot paths vary by One UI settings. Other vendors use the
generic profile. To add a transport, implement children(node) and
read(node, offset, count) following the mock in test_quay.py.

## Verification

Run `.venv/bin/python -m unittest` after setup. The loopback test uses
synthetic data. On macOS with Python 3.12, run
`DROIDQUAY_MOUNT=1 .venv/bin/python -m unittest -v` to also mount a temporary
read-only volume, copy and hash 128 MiB plus 71 bytes, generate a Quick Look
thumbnail and unmount. Allow room for the copy and macOS caches.

Run `bash Connect.command --probe` to check storage count without mounting.
Use `bash Connect.command --wait` to retry initial detection every four seconds.
Stop with Control-C. This mode does not restore an interrupted session.
If detection fails, check the cable supports data and approve the Mac accessory
prompt. If opening fails, quit other MTP clients. For missing storage, unlock
the phone and approve data access again.

For hardware verification use only a newly created disposable phone folder
containing synthetic files. Check the Finder sidebar, browse the folder,
preview an image, and copy a large Unicode-named file into a fresh Mac
directory. Compare hashes against the original fixture. Eject and repeat.
Record OS and library versions, never private filenames, serials or session URLs.
The server exposes all MTP shared storage locally, even during a fixture test.

See [engineering notes and roadmap](ENGINEERING.md) and
[contributing](CONTRIBUTING.md). Project code is MIT licensed.

## Galaxy automatic reconnect and upload trial

Run `bash Connect.command --galaxy` instead of the standard launcher.
Keep it running. The watcher polls Samsung USB sessions and opens Galaxy
directly in Finder. The hidden WebDAV mount is located at
`~/Library/Application Support/DroidQuay/Galaxy`. Use Go to Folder there
while connected. Never save files to the bare mount directory when offline.
WebDAV still uses loopback. A real filesystem extension is future work.
Ejecting manually pauses mounting until a fresh USB session. Close open
files if unmount is busy. Control-C stops the watcher.

For development only, append `--trial DroidQuay-Test-xxxxxxxxxxxx`, replacing
the suffix with the twelve lowercase hex digits of an existing dedicated
fixture folder under Download. Requires a single storage volume. The server
accepts new nonempty regular files directly inside this folder only. Anyone
with the local session URL has these same permissions. Keep other MTP clients
closed and avoid concurrent edits on the phone. No replace, delete, rename,
folder creation, hidden files or metadata writes. The entire mount may look
writable. Finder can report metadata errors and cache an incomplete transfer.
Uploads stage in a private temporary file on the Mac before USB transfer.
Allow enough local space. Do not disconnect during copies. Interrupted writes
can leave partial data. Verify copies independently before relying on them.

## SwiftUI development app

After running the setup and stopping any existing watcher, run
`bash native/build.sh && open .venv/DroidQuay.app` on the development Mac.
Keep the bundle in place. It runs the adjacent Python environment and C
bridge. The menu shows USB state, storage at mount time, Finder shortcuts
and eject controls. Use Quit to stop the watcher before switching builds.
If .venv/trial/name contains exactly an existing trial folder name, the app
requests the scoped upload trial. Otherwise it starts read-only.

## Read-only FSKit development build

The native volume targets the macOS 27 SDK and Swift 6. Run
`bash native/test.sh` for offline volume checks. With libmtp and pkg-config
available, `bash native/probe.sh` links the extension executable and runs
a standalone resource probe. Neither command installs an extension.
The optional `--usb` test requires exclusive access and the local Galaxy
test fixture. Stop the menu app's WebDAV bridge first.

The menu app still uses WebDAV. A native Finder mount requires a signed
and enabled FSKit extension. See ENGINEERING.md for current limitations.
