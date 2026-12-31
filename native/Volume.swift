import FSKit
import Foundation

struct Record: Equatable {
  let name: String
  let storage: UInt32
  let handle: UInt32
  let folder: Bool
  let size: UInt64
  let modified: Int64
}

// The synchronous C API has one device and no callback context parameter.
// Serialize discovery, reads and teardown across every volume instance.
private let usbLock = NSLock()
private nonisolated(unsafe) var records = [Record]()
private nonisolated(unsafe) weak var owner: GalaxyVolume?

final class GalaxyItem: FSItem {
  let record: Record
  fileprivate let number: UInt64
  fileprivate let parent: UInt64
  fileprivate init(_ record: Record, _ number: UInt64, _ parent: UInt64) {
    self.record = record
    self.number = number
    self.parent = parent
    super.init()
  }

  var metadata: FSItem.Attributes {
    let a = FSItem.Attributes()
    a.fileID = FSItem.Identifier(rawValue: number)!
    a.parentID = FSItem.Identifier(rawValue: parent)!
    a.type = record.folder ? .directory : .file
    a.mode = record.folder ? 0o555 : 0o444
    a.uid = getuid()
    a.gid = getgid()
    a.linkCount = 1
    a.flags = 0
    a.size = record.size
    a.allocSize = record.size
    let date = timespec(tv_sec: Int(record.modified), tv_nsec: 0)
    a.modifyTime = date
    a.changeTime = date
    a.accessTime = date
    a.birthTime = date
    return a
  }
}

final class GalaxyVolume: FSVolume, FSVolume.Handler, FSVolume.ReadWriteHandler {
  let maximumLinkCount = 1
  let maximumNameLength = 255
  let restrictsOwnershipChanges = true
  let truncatesLongNames = false
  var requestedMountOptions: FSVolume.MountOptions { .readOnly }
  var supportedVolumeCapabilities: FSVolume.SupportedCapabilities {
    let c = FSVolume.SupportedCapabilities()
    c.caseFormat = .sensitive
    c.supports64BitObjectIDs = true
    c.doesNotSupportSettingFilePermissions = true
    return c
  }
  let volumeStatistics = FSStatFSResult(fileSystemTypeName: "DroidQuay")
  let root = GalaxyItem(
    Record(
      name: "Galaxy", storage: 0, handle: 0,
      folder: true, size: 0, modified: 0), 2, 1)
  private var items = [UInt64: GalaxyItem]()
  private var snapshots = [UInt64: [GalaxyItem]]()
  private var next: UInt64 = 3

  static func connect() throws -> GalaxyVolume {
    try usbLock.withLock {
      guard owner == nil else { throw POSIXError(.EBUSY) }
      guard open_mtp() == 0 else { throw POSIXError(.ENODEV) }
      guard vendor_id() == 0x04e8 else {
        disconnect_usb()
        throw POSIXError(.ENODEV)
      }
      let drive = GalaxyVolume(
        volumeID: .init(uuid: UUID()), volumeName: FSFileName(string: "Galaxy"))
      owner = drive
      drive.items[2] = drive.root
      let stats = drive.volumeStatistics
      stats.blockSize = 4096
      stats.ioSize = 1_048_576
      stats.totalBytes = storage_capacity()
      stats.freeBytes = min(storage_free(), stats.totalBytes)
      stats.availableBytes = stats.freeBytes
      stats.usedBytes = stats.totalBytes - stats.freeBytes
      stats.totalBlocks = stats.totalBytes / 4096
      stats.freeBlocks = stats.freeBytes / 4096
      stats.availableBlocks = stats.freeBlocks
      stats.usedBlocks = stats.totalBlocks - stats.freeBlocks
      return drive
    }
  }

  func closeUSB() {
    usbLock.withLock {
      guard owner === self else { return }
      owner = nil
      items.removeAll()
      snapshots.removeAll()
      disconnect_usb()
    }
  }

  private func checked(_ item: FSItem) throws -> GalaxyItem {
    guard owner === self, let node = item as? GalaxyItem,
      items[node.number] === node
    else { throw POSIXError(.ESTALE) }
    return node
  }

  // Freeze each directory until unmount to keep cookies and object identity stable.
  private func snapshot(_ dir: GalaxyItem) throws -> [GalaxyItem] {
    guard dir.record.folder else { throw POSIXError(.ENOTDIR) }
    if let result = snapshots[dir.number] { return result }
    let records = try listing(dir.record)
    var names = Set<String>()
    var result = [GalaxyItem]()
    for record in records {
      guard names.insert(record.name).inserted else { throw POSIXError(.EEXIST) }
      let node = GalaxyItem(record, next, dir.number)
      next += 1
      items[node.number] = node
      result.append(node)
    }
    snapshots[dir.number] = result
    return result
  }

  private func listing(_ record: Record) throws -> [Record] {
    defer { records.removeAll() }
    let status = children(record.storage, record.handle) {
      raw, storage, handle, folder, size, date in
      guard let raw, let name = String(validatingCString: raw),
        !["", ".", ".."].contains(name), !name.contains("/")
      else { return }
      records.append(
        Record(
          name: name, storage: storage, handle: handle,
          folder: folder != 0, size: size, modified: date))
    }
    guard status == 0 else { throw POSIXError(.EIO) }
    return records
  }

  #if DQ_TRIAL
  // Re-resolve the physical hierarchy independently of Finder's cached nodes.
  func validate(_ route: [GalaxyItem], folder: String) throws -> [Record] {
    try usbLock.withLock {
      guard route.count >= 3 else { throw POSIXError(.EROFS) }
      var parent = root.record
      for (index, node) in route.enumerated() {
        let expected = try checked(node).record
        let live = try listing(parent)
        let name = index == 1 ? "Download" : (index == 2 ? folder : expected.name)
        let matches = index == 0 ? live : live.filter { $0.name == name }
        guard matches.count == 1, let actual = matches.first, actual.folder,
              actual.name == expected.name, actual.storage == expected.storage,
              actual.handle == expected.handle, actual.handle != 0,
              index == 0 || actual.handle != UInt32.max else { throw POSIXError(.ESTALE) }
        parent = actual
      }
      return try listing(parent)
    }
  }

  func invalidate(_ folder: GalaxyItem) {
    usbLock.withLock {
      for item in snapshots.removeValue(forKey: folder.number) ?? [] {
        items.removeValue(forKey: item.number)
      }
    }
  }
  #endif

  func lookup(_ name: String, in item: FSItem) throws -> GalaxyItem {
    try usbLock.withLock {
      let dir = try checked(item)
      guard let child = try snapshot(dir).first(where: { $0.record.name == name })
      else { throw POSIXError(.ENOENT) }
      return child
    }
  }

  func page(
    _ item: FSItem, start: UInt64, dots: Bool,
    emit: (String, GalaxyItem, UInt64) -> Bool
  ) throws {
    let (dir, parent, entries) = try usbLock.withLock {
      let dir = try checked(item)
      return (dir, items[dir.parent] ?? root, try snapshot(dir))
    }
    let prefix = dots ? 2 : 0
    let end = entries.count + prefix
    guard start <= UInt64(end) else { throw POSIXError(.EINVAL) }
    for i in Int(start)..<end {
      let node = i < prefix ? (i == 0 ? dir : parent) : entries[i - prefix]
      let name = i < prefix ? (i == 0 ? "." : "..") : node.record.name
      if !emit(name, node, UInt64(i + 1)) { break }
    }
  }

  func transfer(
    _ item: FSItem, offset: Int64, length: Int,
    buffer: UnsafeMutableRawBufferPointer
  ) throws -> Int {
    try usbLock.withLock {
      let node = try checked(item)
      guard !node.record.folder else { throw POSIXError(.EISDIR) }
      guard offset >= 0, length >= 0, length <= buffer.count else { throw POSIXError(.EINVAL) }
      guard UInt64(offset) < node.record.size else { return 0 }
      let limit = Int(min(UInt64(length), node.record.size - UInt64(offset)))
      var done = 0
      while done < limit {
        let count = UInt32(min(limit - done, 1_048_576))
        let got = chunk(
          node.record.handle, UInt64(offset) + UInt64(done), count,
          buffer.baseAddress!.advanced(by: done).assumingMemoryBound(to: UInt8.self))
        guard got > 0 else { throw POSIXError(.EIO) }
        done += Int(got)
      }
      return done
    }
  }

  func activateVolume(options: FSTaskOptions) async throws -> FSActivateResult {
    try required(FSActivateResult(rootItem: root))
  }
  func deactivateVolume(options: FSDeactivateOptions) async throws { closeUSB() }
  func mount(options: FSTaskOptions) async throws {}
  func unmount() async {}
  func synchronize(flags: FSSyncFlags) async throws {}
  func reclaimItem(_ item: FSItem) async throws {}  // retained by session snapshot

  func lookupItem(named name: FSFileName, in dir: FSItem, context: FSContext) async throws
    -> FSLookupItemResult
  {
    guard let text = name.string else { throw POSIXError(.EINVAL) }
    let node = try lookup(text, in: dir)
    return try required(
      FSLookupItemResult(
        foundItem: node, itemName: FSFileName(string: node.record.name),
        itemAttributes: node.metadata))
  }

  func attributes(
    _ request: FSItem.GetAttributesRequest, of item: FSItem,
    context: FSContext
  ) async throws -> FSGetAttributesResult {
    try required(FSGetAttributesResult(attributes: usbLock.withLock { try checked(item).metadata }))
  }

  func enumerateDirectory(
    _ dir: FSItem, startingAt cookie: FSDirectoryCookie,
    verifier: FSDirectoryVerifier, attributes: FSItem.GetAttributesRequest?,
    packer: FSDirectoryEntryPacker, context: FSContext
  ) async throws -> FSEnumerateDirectoryResult {
    let current = FSDirectoryVerifier(rawValue: try usbLock.withLock { try checked(dir).number })
    guard verifier == .initial || verifier == current else { throw POSIXError(.ESTALE) }
    try page(dir, start: cookie.rawValue, dots: attributes == nil) { name, item, next in
      let info = item.metadata
      return packer.packEntry(
        name: FSFileName(string: name), itemType: info.type,
        itemID: info.fileID, nextCookie: .init(rawValue: next),
        attributes: attributes == nil ? nil : info)
    }
    return try required(FSEnumerateDirectoryResult(verifier: current.rawValue))
  }

  func read(
    from item: FSItem, at offset: off_t, length: Int,
    into buffer: FSMutableFileDataBuffer
  ) async throws -> FSReadFileResult {
    let bytes = try buffer.withUnsafeMutableBytes {
      try transfer(item, offset: offset, length: length, buffer: $0)
    }
    return try required(
      FSReadFileResult(
        bytesRead: bytes, itemAttributes: usbLock.withLock { try checked(item).metadata }))
  }
  func write(contents: Data, to: FSItem, at: off_t) async throws -> FSWriteFileResult {
    throw POSIXError(.EROFS)
  }
  func setAttributes(_ a: FSItem.SetAttributesRequest, on: FSItem, context: FSContext) async throws
    -> FSSetAttributesResult
  { throw POSIXError(.EROFS) }
  func createItem(
    named: FSFileName, type: FSItem.ItemType, in: FSItem, attributes: FSItem.SetAttributesRequest,
    context: FSContext
  ) async throws -> FSCreateItemResult { throw POSIXError(.EROFS) }
  func createLink(to: FSItem, named: FSFileName, in: FSItem, context: FSContext) async throws
    -> FSCreateLinkResult
  { throw POSIXError(.EROFS) }
  func createSymbolicLink(
    named: FSFileName, in: FSItem, attributes: FSItem.SetAttributesRequest,
    linkContents: FSFileName, context: FSContext
  ) async throws -> FSCreateSymlinkResult { throw POSIXError(.EROFS) }
  func removeItem(_ item: FSItem, named: FSFileName, from: FSItem, context: FSContext) async throws
    -> FSRemoveItemResult
  { throw POSIXError(.EROFS) }
  func renameItem(
    _ item: FSItem, inDirectory: FSItem, named: FSFileName, to: FSFileName,
    inDirectory destination: FSItem, overItem: FSItem?, context: FSContext
  ) async throws -> FSRenameItemResult { throw POSIXError(.EROFS) }
  func readSymbolicLink(_ item: FSItem, context: FSContext) async throws -> FSReadSymlinkResult {
    throw POSIXError(.EINVAL)
  }
}

private func required<T>(_ result: T?) throws -> T {
  guard let result else { throw POSIXError(.EIO) }
  return result
}
