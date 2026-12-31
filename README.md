# DroidQuay

Browse an Android phone in macOS Finder over USB. Open folders, preview files
and drag copies onto your Mac. Read-only by default. Early prototype targeting Galaxy S25
Ultra. Read-only Galaxy USB mounting and copy tests passed. No phone app, root, cloud
account or USB debugging required for files.

## Local Galaxy drive · macOS 27

The SwiftUI app mounts a Samsung phone as an ejectable, read-only local
volume using the **macFUSE (local)** FSKit module. No WebDAV, Python runtime,
kernel extension approval or developer membership is needed for this path.
The separately installed [macFUSE 5.5](https://github.com/macfuse/macfuse/releases/tag/macfuse-5.5.0)
package contains both user-space and kernel components. DroidQuay selects
only the FSKit backend. Leave Full Security enabled. Some macFUSE components
are closed source and carry separate license terms.

1. Install macFUSE 5.5 and enable **macFUSE (local)** under System Settings →
   General → Login Items & Extensions → File System Extensions.
2. To build from source, install Xcode 27, libmtp and pkg-config
   (for example `brew install libmtp pkgconf`). Run `bash native/build.sh`
   and open `.venv/local/DroidQuay.app`. This is a local development build.
3. Close competing MTP clients. Unlock one Galaxy, connect a USB data cable,
   select File transfer and allow access. Look for Galaxy under Finder
   Locations or use the drive menu → Open Galaxy in Finder.
4. Eject before unplugging. After an intentional Finder eject, reconnect USB
   to start a new session. Use Stop & Eject or Quit to stop the menu watcher.

The drive shows shared storage only. Directory listings are cached until
eject. To see newly added files, reconnect. Use `bash native/check-drive.sh`
to verify a running build installed in ~/Applications, or pass its app path.
Do not start a second DroidQuay bridge while mounted.

## Local drive upload trial

The standard build remains read-only. For development, create a dedicated
folder directly under Download on the phone named DroidQuay-Test- followed
by twelve lowercase hex digits. Store only its exact folder name, without
a newline, in the untracked .venv/trial/name file. Run
`DQ_TRIAL=1 bash native/build.sh` to build .venv/local/DroidQuayTrial.app.
Quit the standard app first. Do not share the configured trial bundle.

Choose **Open Test Folder** in the drive menu. Drag a new, nonempty regular
file into that folder. Wait for **Upload verified on Galaxy** before
ejecting. Copying out is available throughout shared storage. Keep originals
on your Mac. Finder can finish before the phone transfer is verified.
Avoid concurrent changes on the phone. New folders and nested copies are supported inside the trial folder.
Rename or move verified uploads and new folders within the test tree.
Use separate steps to rename and move. Existing destinations, case-only
renames and changes to items from previous sessions are rejected. Only
folders created in the current session can receive nested writes. Empty
files, resource forks and preservation of Mac metadata are unsupported.

**Recovery** — Use Option–Command–Delete on a verified upload. Before
removing a file, DroidQuay saves and verifies a local copy. If the backup
fails, deletion is refused. Empty folders have no backup. The phone's
Trash is not involved. Use **Open Recovery Folder** in the trial app and
drag the file back into the test folder. Choose a new name on the Mac
if the destination is occupied. Every deletion has its own UUID folder
under `~/Library/Application Support/DroidQuay/Recovery`, preserving the
relative path. Backups stay on the Mac until you remove them and consume
disk space. They contain file data in plain form under your user account.

All other phone locations remain read-only. Quit the trial and start
the standard app to return to a fully read-only mount.

## Legacy WebDAV launcher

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

## Experimental standalone FSKit extension

The native volume targets the macOS 27 SDK and Swift 6. Run
`bash native/test.sh` for offline volume checks. With libmtp and pkg-config
available, `bash native/probe.sh` links the extension executable and runs
a standalone resource probe. Neither command installs an extension.
The optional `--usb` test requires exclusive access and the local Galaxy
test fixture. Stop the menu app and any WebDAV bridge first.

The standalone extension requires its own authorized signing identity.
The local drive above uses the signed macFUSE extension instead. See ENGINEERING.md for current limitations.
