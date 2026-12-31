# DroidQuay

Browse an Android phone in macOS Finder over USB. Open folders, preview files
and drag copies onto your Mac. Early read-only prototype targeting Galaxy S25
Ultra. Mac and physical phone testing is pending. No phone app, root, cloud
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
when attempting to write metadata. Upload, rename, delete, background
reconnection and automatic launch on cable insertion are future work.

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
No phone write operations are implemented.

Add a vendor ID and Profile in profiles.py. Profiles currently determine the
volume URL name and printed folder hints. Samsung uses USB ID 04e8.
Actual screenshot paths vary by One UI settings. Other vendors use the
generic profile. To add a transport, implement children(node) and
read(node, offset, count) following the mock in test_quay.py.

## Verification

Run `.venv/bin/python -m unittest` after setup. The loopback test uses
synthetic data. For a Galaxy hardware check, compare the Camera listing
with My Files, Quick Look a JPEG, copy a large video, and verify its size
and playback. Check a Unicode filename and repeat after eject and reconnect.
Report macOS, One UI and libmtp versions with results. Redact session URLs,
serial numbers and personal file names.

MIT licensed project code. Dependencies retain their respective licenses.
