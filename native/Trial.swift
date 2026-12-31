#if DQ_TRIAL
  import Foundation
  import CryptoKit

  // Accessed only from the single-threaded FUSE loop. Never accept a destination
  // from a command-line argument, writable file on the volume or path prefix.
  nonisolated(unsafe) var trial: Trial?

  final class Stage {
    let path: String
    let fd: Int32
    var error: Int32 = 0

    init() throws {
      let url = FileManager.default.temporaryDirectory.appendingPathComponent(
        "dq-" + UUID().uuidString)
      path = url.path
      fd = Darwin.open(path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, 0o600)
      guard fd >= 0 else { throw POSIXError(.EIO) }
    }
    deinit {
      Darwin.close(fd)
      Darwin.unlink(path)
    }
    func attributes(_ output: UnsafeMutablePointer<stat>) -> Int32 {
      fstat(fd, output) == 0 ? 0 : -EIO
    }
  }

  final class Trial {
    var recoveryRoot = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/DroidQuay/Recovery")
    let volume: GalaxyVolume
    let route: [GalaxyItem]
    let folder: GalaxyItem
    let name: String
    var directories = [String: UInt32]()
    var pending = [String: Stage]()
    var receipts = [String: (Record, SHA256.Digest)]()

    init(volume: GalaxyVolume) throws {
      let config = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/TrialFolder")
      name = try String(contentsOf: config, encoding: .utf8)
      guard name.wholeMatch(of: /DroidQuay-Test-[0-9a-f]{12}/) != nil else {
        throw POSIXError(.EINVAL)
      }
      self.volume = volume
      var roots = [GalaxyItem]()
      try volume.page(volume.root, start: 0, dots: false) { _, node, _ in
        roots.append(node)
        return true
      }
      guard roots.count == 1 else { throw POSIXError(.ENODEV) }
      let download = try volume.lookup("Download", in: roots[0])
      folder = try volume.lookup(name, in: download)
      route = [roots[0], download, folder]
      _ = try listing()
    }

    func listing() throws -> [Record] { try volume.validate(route, folder: name) }

    func resolve(_ path: String) throws -> (GalaxyItem, String, [Record]) {
      let parts = path.components(separatedBy: "/")
      guard parts.count >= 5, parts.count <= 36,
        Array(parts.prefix(4)) == ["", route[0].record.name, "Download", name]
      else { throw POSIXError(.EROFS) }
      var nodes = route
      var parent = folder
      for index in 4..<(parts.count - 1) {
        let key = parts.prefix(index + 1).joined(separator: "/")
        guard let id = directories[key] else { throw POSIXError(.EROFS) }
        parent = try volume.lookup(parts[index], in: parent)
        guard parent.record.folder, parent.record.handle == id else { throw POSIXError(.ESTALE) }
        nodes.append(parent)
      }
      let file = parts.last!.precomposedStringWithCanonicalMapping
      guard !file.isEmpty, !file.hasPrefix("."), !file.hasSuffix("."), !file.hasSuffix(" "),
        file.utf8.count <= 240, file.rangeOfCharacter(from: .controlCharacters) == nil,
        !file.contains(where: { "\\:*?\"<>|".contains($0) })
      else { throw POSIXError(.EINVAL) }
      return (parent, file, try volume.validate(nodes, folder: name))
    }

    func newName(_ path: String) throws -> (GalaxyItem, String) {
      let (dir, file, entries) = try resolve(path)
      guard !pending.keys.contains(where: { $0.caseInsensitiveCompare(path) == .orderedSame }),
        !entries.contains(where: { $0.name.caseInsensitiveCompare(file) == .orderedSame })
      else { throw POSIXError(.EEXIST) }
      return (dir, file)
    }

    func mkdir(_ path: String) throws {
      let (dir, file) = try newName(path)
      let id = trial_mkdir(dir.record.storage, dir.record.handle, file)
      volume.invalidate(dir)
      guard id != 0, id != UInt32.max else { throw POSIXError(.EIO) }
      let item = try volume.lookup(file, in: dir)
      guard item.record.folder, item.record.handle == id else { throw POSIXError(.ESTALE) }
      directories[path] = id
    }

    func rmdir(_ path: String) throws {
      guard let id = directories[path] else { throw POSIXError(.EPERM) }
      let (dir, file, entries) = try resolve(path)
      guard entries.contains(where: { $0.folder && $0.name == file && $0.handle == id }),
        !pending.keys.contains(where: { $0.hasPrefix(path + "/") }),
        trial_rmdir(dir.record.storage, dir.record.handle, id, file) == 0
      else { throw POSIXError(.ENOTEMPTY) }
      directories.removeValue(forKey: path)
      volume.invalidate(dir)
    }

    func digest(_ item: GalaxyItem, copy: FileHandle? = nil) throws -> SHA256.Digest {
      var hash = SHA256()
      var bytes = [UInt8](repeating: 0, count: 1_048_576)
      var offset: Int64 = 0
      while UInt64(offset) < item.record.size {
        let got = try bytes.withUnsafeMutableBytes {
          try volume.transfer(item, offset: offset, length: $0.count, buffer: $0)
        }
        guard got > 0 else { throw POSIXError(.EIO) }
        let data = Data(bytes.prefix(got))
        try copy?.write(contentsOf: data)
        hash.update(data: data)
        offset += Int64(got)
      }
      return hash.finalize()
    }

    func commit(_ path: String) throws {
      guard let stage = pending[path] else { return }
      guard stage.error == 0 else {
        pending.removeValue(forKey: path)
        status("failed")
        throw POSIXError(.EIO)
      }
      var attrs = stat()
      guard fstat(stage.fd, &attrs) == 0 else { throw POSIXError(.EIO) }
      if attrs.st_size == 0 { return }  // FSKit closes CREATE before OPEN.
      pending.removeValue(forKey: path)
      status("send")
      var verified = false
      defer { status(verified ? "verified" : "failed") }
      let (folder, file) = try newName(path)
      let parent = folder.record
      let id = upload_new(parent.storage, parent.handle, file, stage.path, UInt64(attrs.st_size))
      volume.invalidate(folder)
      guard id != 0 else { throw POSIXError(.EIO) }
      let item = try volume.lookup(file, in: folder)
      guard item.record.handle == id, item.record.size == UInt64(attrs.st_size) else {
        throw POSIXError(.EIO)
      }
      let source = try FileHandle(forReadingFrom: URL(fileURLWithPath: stage.path))
      defer { try? source.close() }
      var hash = SHA256()
      while let data = try source.read(upToCount: 1_048_576), !data.isEmpty {
        hash.update(data: data)
      }
      let expected = hash.finalize()
      guard try digest(item) == expected else { throw POSIXError(.EIO) }
      receipts[path] = (item.record, expected)
      verified = true
    }

    private func status(_ value: String) {
      try? FileHandle.standardOutput.write(contentsOf: Data("DQ:\(value)\n".utf8))
    }

    // Keep an independent Mac copy. A failed or partial backup never authorizes unlink.
    func backup(_ item: GalaxyItem, path: String, expected: SHA256.Digest) throws {
      let fm = FileManager.default
      let base = recoveryRoot
      try fm.createDirectory(
        at: base, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      guard base.resolvingSymlinksInPath().path == base.standardizedFileURL.path else {
        throw POSIXError(.EPERM)
      }
      let batch = base.appendingPathComponent(UUID().uuidString)
      guard Darwin.mkdir(batch.path, 0o700) == 0 else { throw POSIXError(.EIO) }
      let relative = path.components(separatedBy: "/").dropFirst(4).joined(separator: "/")
      let saved = batch.appendingPathComponent(relative)
      try fm.createDirectory(
        at: saved.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      let fd = Darwin.open(saved.path, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
      guard fd >= 0 else { throw POSIXError(.EIO) }
      let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      var complete = false
      defer { if !complete { try? fm.removeItem(at: saved) } }
      guard try digest(item, copy: output) == expected else { throw POSIXError(.ESTALE) }
      try output.synchronize()
      try output.seek(toOffset: 0)
      var hash = SHA256()
      while let data = try output.read(upToCount: 1_048_576), !data.isEmpty {
        hash.update(data: data)
      }
      guard hash.finalize() == expected else { throw POSIXError(.EIO) }
      try output.close()
      complete = true
    }

    func relocate(_ from: String, _ to: String) throws {
      guard pending[to] == nil else { throw POSIXError(.EEXIST) }
      guard !pending.keys.contains(where: { $0 == from || $0.hasPrefix(from + "/") }),
        !to.hasPrefix(from + "/")
      else { throw POSIXError(.EBUSY) }
      let (src, old, entries) = try resolve(from)
      let node = try volume.lookup(old, in: src)
      let record = node.record
      if record.folder {
        guard directories[from] == record.handle else { throw POSIXError(.EPERM) }
        try checkContents(node, path: from)
      } else {
        guard let (saved, hash) = receipts[from], saved == record, try digest(node) == hash
        else { throw POSIXError(.EPERM) }
      }
      guard entries.contains(where: { $0.handle == record.handle && $0.name == old }),
        try resolve(from).2.contains(where: { $0.handle == record.handle && $0.name == old })
      else { throw POSIXError(.ESTALE) }
      let (dest, new) = try newName(to)
      guard src === dest || old == new else { throw POSIXError(.ENOTSUP) }
      guard
        trial_relocate(
          record.storage, src.record.handle, record.handle, record.name,
          dest.record.handle, new, record.folder ? 1 : 0) == 0
      else { throw POSIXError(.EIO) }
      volume.invalidate(src)
      if src !== dest { volume.invalidate(dest) }
      let fresh = try resolve(to).0
      let moved = try volume.lookup(new, in: fresh)
      guard moved.record.handle == record.handle else { throw POSIXError(.ESTALE) }
      if record.folder {
        for (key, id) in directories where key == from || key.hasPrefix(from + "/") {
          directories.removeValue(forKey: key)
          directories[to + key.dropFirst(from.count)] = id
        }
        for (key, value) in receipts where key.hasPrefix(from + "/") {
          receipts.removeValue(forKey: key)
          receipts[to + key.dropFirst(from.count)] = value
        }
      } else if let (_, hash) = receipts.removeValue(forKey: from) {
        guard try digest(moved) == hash else { throw POSIXError(.EIO) }
        receipts[to] = (moved.record, hash)
      }
    }

    private func checkContents(_ dir: GalaxyItem, path: String) throws {
      let (_, _, items) = try resolve(path + "/check")
      for record in items {
        let key = path + "/" + record.name
        let child = try volume.lookup(record.name, in: dir)
        if record.folder {
          guard directories[key] == record.handle else { throw POSIXError(.EPERM) }
          try checkContents(child, path: key)
        } else {
          guard let (saved, hash) = receipts[key], saved == record, try digest(child) == hash
          else { throw POSIXError(.EPERM) }
        }
      }
    }

    func remove(_ path: String) throws {
      let (folder, file, entries) = try resolve(path)
      if pending.removeValue(forKey: path) != nil { return }
      guard let (record, hash) = receipts[path], !record.folder,
        entries.contains(record)
      else { throw POSIXError(.EPERM) }
      let item = try volume.lookup(file, in: folder)
      guard item.record == record else { throw POSIXError(.ESTALE) }
      try backup(item, path: path, expected: hash)
      guard
        try resolve(path).2.contains(record)
      else { throw POSIXError(.ESTALE) }
      guard
        delete_trial_file(
          record.storage, folder.record.handle, record.handle,
          record.name, record.size) == 0
      else { throw POSIXError(.EIO) }
      status("deleted")
      receipts.removeValue(forKey: path)
      volume.invalidate(folder)
    }
  }

  private func perform(_ raw: UnsafePointer<CChar>, _ body: (Trial, String) throws -> Int32)
    -> Int32
  {
    guard let trial, let path = String(validatingCString: raw) else { return -EROFS }
    do { return try body(trial, path) } catch let error as POSIXError {
      return -error.code.rawValue
    } catch { return -EIO }
  }

  @_cdecl("create_directory")
  func createDirectory(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in
      try trial.mkdir(path)
      return 0
    }
  }

  @_cdecl("remove_directory")
  func removeDirectory(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in
      try trial.rmdir(path)
      return 0
    }
  }

  @_cdecl("trial_rename")
  func renameUpload(_ src: UnsafePointer<CChar>, _ dest: UnsafePointer<CChar>) -> Int32 {
    perform(src) { trial, path in
      guard let target = String(validatingCString: dest) else { return -EINVAL }
      try trial.relocate(path, target)
      return 0
    }
  }

  @_cdecl("trial_create")
  func createStage(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in
      guard trial.pending.count < 64 else { return -EMFILE }
      guard trial.pending[path] == nil else { return -EEXIST }
      _ = try trial.newName(path)
      trial.pending[path] = try Stage()
      return 0
    }
  }

  @_cdecl("trial_write")
  func writeStage(
    _ raw: UnsafePointer<CChar>, _ bytes: UnsafeRawPointer, _ count: Int32, _ off: Int64
  ) -> Int32 {
    perform(raw) { trial, path in
      guard let stage = trial.pending[path], count >= 0, off >= 0 else { return -EROFS }
      let n = pwrite(stage.fd, bytes, Int(count), off)
      guard n == count else {
        stage.error = n < 0 ? errno : EIO
        return -stage.error
      }
      return count
    }
  }

  @_cdecl("trial_finish")
  func finishStage(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in
      try trial.commit(path)
      return 0
    }
  }

  @_cdecl("trial_unlink")
  func removeUpload(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in
      try trial.remove(path)
      return 0
    }
  }

  @_cdecl("trial_pending")
  func pendingStage(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in trial.pending[path] == nil ? 0 : 1 }
  }

  @_cdecl("trial_resize")
  func resizeStage(_ raw: UnsafePointer<CChar>, _ size: Int64) -> Int32 {
    perform(raw) { trial, path in
      guard let stage = trial.pending[path] else {
        return size < 0 && (trial.directories[path] != nil || trial.receipts[path] != nil)
          ? 0 : -EROFS
      }
      if size >= 0 && ftruncate(stage.fd, size) != 0 {
        stage.error = errno
        return -stage.error
      }
      return 0
    }
  }

  @_cdecl("trial_metadata")
  func trialMetadata(_ raw: UnsafePointer<CChar>) -> Int32 {
    perform(raw) { trial, path in
      if trial.directories[path] != nil { return 0 }
      return trial.pending[path] != nil || trial.receipts[path] != nil ? 0 : -EROFS
    }
  }
#endif
