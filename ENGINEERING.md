# USB engineering notes and roadmap

## Current decision

Use macFUSE 5.5 in local FSKit mode for the Galaxy menu app. The Swift
adapter calls the same GalaxyVolume reader as the standalone extension.
The C adapter fixes backend=fskit,local,ro and provides no write operations.
The helper is built with DROIDQUAY_READ_ONLY. macFUSE is an external
dependency, never bundled. Retain the legacy WebDAV path for installations
without macFUSE. Review redistribution terms before distributing any builds.

On macOS 27.2.1 the signed macFUSE module mounted the S25 Ultra as Galaxy.
The OS reported local, read-only, browsable and ejectable. A 134,217,799-byte
test file matched its SHA-256 after a tail seek and full read. Quick Look
produced a thumbnail. The installed app uses no Python or HTTP server.
After physical disconnect and reconnect, the menu watcher started a fresh
helper and remounted automatically. The checksum and thumbnail passed again.
The app monitors transient IORegistry entry IDs and does not store serials.
See [macFUSE backends](https://github.com/macfuse/macfuse/wiki/FUSE-Backends).

* [libmtp](https://github.com/libmtp/libmtp) provides uncached enumeration
  and partial reads. Verify Samsung partial reads above 4 GiB, empty folders,
  locked storage and cable loss. Check the phone independently after each test.
* [File Provider](https://developer.apple.com/documentation/fileprovider)
  offers Finder integration and managed local copies. Offline changes need a
  conflict policy for phones that disappear. Evaluate disk use on large media.
* [FSKit](https://developer.apple.com/documentation/fskit) deserves a separate
  trial for native filesystem operations. Verify support for a non-block MTP
  resource, deployment targets, extension approval and cancellation first.
* [macFUSE](https://github.com/macfuse/macfuse/wiki/Open-Source-Status)
  adds installation and redistribution constraints. Some components are closed.
  Avoid making it mandatory.

## Milestones

1. Validate USB and Finder on S25 Ultra. Handle disconnect by retiring the
   mount and cache before opening a fresh session. Test repeated connections
   and invalidate stale file handles. Isolate each device in its own process
   while the bridge stores one global phone pointer.
2. Test writes only in disposable storage. Start with exclusive new uploads,
   progress, cancellation and verification. Design recovery for partial writes
   before enabling replacement, rename, move or deletion. Keep read-only mode.
3. Build a SwiftUI menu bar app with storage capacity, status, preferences
   and optional login. Package the transport and server in a signed DMG.
   Verify library redistribution, clean Mac launch and Intel compatibility.
4. After reliable USB, study [KDE Connect](https://invent.kde.org/network/kdeconnect-kde)
   for paired features and [LocalSend](https://github.com/localsend/localsend)
   for nearby sharing. Make pairing and clipboard, notification, camera,
   media and messaging permissions opt-in. Keep mirroring separate.
   [OpenMTP](https://github.com/ganeshrvel/openmtp) and
   [Android File Transfer for Linux](https://github.com/whoozle/android-file-transfer-linux)
   are comparison clients for USB behavior. No code imported from these projects.

## Development dependency inventory

The local arm64 trial used dynamically linked libmtp 1.1.23 and libusb 1.0.30
(both LGPL-2.1-or-later), pkgconf 3.0.11 (ISC, build only), Apple tools
and Python 3.12 (PSF). Python packages include WsgiDAV (MIT), Cheroot (BSD),
defusedxml (PSF), json5 (Apache-2.0), Jinja2 and MarkupSafe (BSD),
PyYAML, jaraco.functools and more-itertools (MIT). Direct pins are in
requirements.txt. Optional external tools include [scrcpy](https://github.com/Genymobile/scrcpy)
(Apache-2.0) and adb from Android Platform Tools under its distribution terms.
No third-party binaries are committed. Before shipping binaries collect exact
licenses and notices, provide corresponding LGPL source and preserve library
replacement. Review the final bundle separately.

## Galaxy S25 Ultra hardware results

Apple Silicon, macOS 27.2.1, libmtp 1.1.23. The unlocked Samsung phone in
file transfer mode exposed one shared volume. A temporary libmtp helper
received PTP 0x2009 (invalid object handle) creating a folder with parent 0.
Using the actual Download folder handle worked. Test the MTP root sentinel
separately before implementing root writes. This was fixture setup only,
not Finder upload support.

Two read-only mount_webdav sessions, separated by safe unmount and physical
USB reconnection, exposed only the test path through a filtered provider.
Finder accepted the open request. Each session listed the accented and
Korean filename, copied a 179-byte PNG and 134,217,799 random bytes to
temporary Mac files, matched both original SHA-256 digests, generated a
Quick Look thumbnail with qlmanage and unmounted cleanly. The larger copies
took 1.81 and 2.07 seconds from open through buffered writes, excluding
hashing. These are cached filesystem timings, not raw USB benchmarks.

This does not test unexpected cable loss, automatic remount, Finder drag
gestures, sustained multi-gigabyte transfers or actual sidebar visibility.

## Scoped WebDAV upload trial

The macOS WebDAV client issued an empty PUT, LOCK, data PUT and UNLOCK.
Reserve names in memory and reject AppleDouble sidecars. Stage a complete
body on local disk, refresh the target handle and check for collisions before
libmtp sends a new object. MTP does not guarantee atomic exclusive creation
against simultaneous edits on the phone.

A first mounted write closed without error but returned an empty readback.
Its cause remains unresolved. After remounting, a fresh Unicode filename
accepted 134,217,799 bytes. A separate HTTP GET bypassed the Mac filesystem
cache and read matching SHA-256 data from MTP. This exercised the macOS
filesystem API, not a physical drag gesture. Do not rely on close alone.

The Samsung watcher tracks USB session changes in memory and creates a new
server, capability URL and provider cache for each mount. The nobrowse flag
keeps the WebDAV host out of normal volume discovery. Finder can still show
network metadata. Investigate FSKit FSGenericURLResource for a future native
extension. No filesystem extensions are installed by the watcher.

Hardware reconnect passed once on the S25 Ultra. With transfers idle, the
watcher detected cable removal and unmounted. libmtp logged close errors
on the missing device. The watcher survived, retried while shared storage
was unavailable, then mounted automatically when Android granted access.
A new mounted read matched the original 134,217,799-byte file by SHA-256.
Mid-upload disconnection remains untested.

## Native read-only volume

GalaxyFS recognizes only `droidquay://galaxy/` and loads a GalaxyVolume
using the macOS 27 FSVolume.Handler and ReadWriteHandler protocols.
The resource URL is a selector with no network endpoint. Only one MTP
session is allowed. All USB operations share a lock. Reads go directly
into the caller's buffer in requests of at most 1 MiB. The native build
excludes the upload helper and requests a read-only mount. Mutation
handlers return EROFS, including in the WebDAV trial folder.

Directory snapshots preserve item identity and paging cookies until
unload. Remount to refresh. Memory use grows with visited directories.
Colliding normalized names currently fail enumeration. USB removal during
a read and the lifecycle of the extension in Finder remain untested.

With WebDAV stopped, the standalone volume on a Galaxy S25 Ultra passed
Unicode lookup, parent identity, paged enumeration, FSKit result creation,
end-of-file, partial tail and stale-handle checks. A 134,217,799-byte
read matched the original SHA-256. These exercises use the same volume
methods as the handlers but do not simulate macOS kernel dispatch.

The build validates the extension metadata and links the executable only.
Embedding, dependency bundling, signing with the FSKit entitlement and
enabling the extension need separate validation. Get user approval before
installing or enabling it. Check sandboxed USB access first. If unavailable,
evaluate a signed app-owned XPC transport. Never run two MTP clients.
Test Finder sidebar, Quick Look, ejection and reconnect before switching
the menu app away from WebDAV.

References: [Apple FSKit sample](https://developer.apple.com/documentation/fskit/building-a-passthrough-file-system)
and [generic resources](https://developer.apple.com/documentation/fskit/fsgenericurlresource).

## Local extension packaging and signing test

On macOS 27, `bash native/package-test.sh` builds an isolated test host in
.venv, embeds a read-only ExtensionKit module and bundles libmtp and libusb.
The script does not install or activate anything. The ad hoc signatures are
only for inspecting the layout and verifying the nested code. Do not
distribute the test bundle or expect an ad hoc build to mount.

During the hardware trial, macOS registered the installed host. Before
user approval, mount reported a disabled module. After approval, FSKit
initiated launch but Apple Mobile File Integrity rejected the restricted
entitlement on the ad hoc executable (error -424). ExtensionKit returned
error 2. A successful codesign verification alone does not establish
entitlement authorization.

For native testing use an authorized Apple Development identity and a
matching macOS provisioning profile with FSKit Module enabled. See
[Apple's macOS capability table](https://developer.apple.com/help/account/reference/supported-capabilities-macos).
After provisioning, signing, installation and user approval, stop the
WebDAV client and use `bash native/mount-test.sh` to request a read-only
mount. This mount remains unverified. Keep platform security enabled.

## Local drive trial scope

The separate DQ_TRIAL build embeds one developer-configured folder name.
The mount uses the single-threaded macFUSE FSKit loop. Only the exact
test directory and newly created descendants advertise owner write permission. Every upload rechecks the
live volume, parent handles and filename before sending a new MTP object.
The phone cannot provide an atomic check-and-create against concurrent
on-device changes. Use disposable files only.

On macOS 27, CREATE and SETATTR may be followed by RELEASE before the
actual OPEN and WRITE. Empty reservations survive that first release.
Data is staged in a mode-0600 temporary file on the Mac. The first
nonempty flush or release sends the file and verifies the MTP readback
with SHA-256. Interrupted copies can leave partial files and abrupt process
termination can leave temporary data. Extended attributes are not preserved.
Do not use the trial for editing files in place or incremental saves.

Successful verification creates an in-memory receipt. Unlink checks the
folder identity, filename, handle, size, metadata and digest, then checks
the object's immediate parent and type through libmtp before deletion.
There is no recursive removal, move to Trash or replacement operation.
Receipts expire when the helper exits. Tests in native/test.sh use a fake
transport for rejected operations. A real S25 Ultra passed a 134,217,799
byte mounted copy, checksum and unlink test with generated Unicode names.

Finder reported 100078 (ENOSYS) on a folder drag before mkdir was
implemented. The trial now records new directory handles in memory and
revalidates every component from the storage root before writes. An
existing subdirectory cannot be used as a destination. New directories
can be removed only after checking for pending writes and verifying the
live MTP directory is empty. Do not edit the test tree concurrently on
the phone. MTP checks and mutations are separate requests.

## Trial recovery and relocation

For file deletion, stream from the current MTP object into an exclusive
0600 file in a new 0700 recovery directory on the Mac. Compare the incoming
digest to the session receipt, synchronize, reread and verify the backup.
Recheck the live parent and object metadata before MTP removal. A failed
delete may leave a redundant backup. macOS Trash is not used.

Rename and move use separate MTP operations. The adapter rejects destination
collisions and combined move-and-rename requests. It verifies the current
session's source tree and refreshes the destination parent after moves.
A concurrent change by an Android app can race MTP operations. Avoid edits
on the phone while testing. Changes to a directory are not transactional.

S25 Ultra tests included Unicode rename, refused replacement, file move,
nonempty folder rename and move, verified backup, restoration and cleanup.
A test helper with an unavailable recovery destination returned EIO and
left the disposable phone file readable. Tests exercised the mounted
filesystem API rather than automating Finder keyboard shortcuts.
