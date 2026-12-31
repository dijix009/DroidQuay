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
    let volume: GalaxyVolume
    let route: [GalaxyItem]
    let folder: GalaxyItem
    let name: String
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

    static func leaf(_ path: String, storage: String, folder: String) throws -> String {
      let parts = path.components(separatedBy: "/")
      guard parts.count == 5, Array(parts.prefix(4)) == ["", storage, "Download", folder] else {
        throw POSIXError(.EROFS)
      }
      let file = parts[4].precomposedStringWithCanonicalMapping
      guard !file.isEmpty, !file.hasPrefix("."), !file.hasSuffix("."), !file.hasSuffix(" "),
        file.utf8.count <= 240, file.rangeOfCharacter(from: .controlCharacters) == nil,
        !file.contains(where: { "\\:*?\"<>|".contains($0) })
      else { throw POSIXError(.EINVAL) }
      return file
    }

    func newName(_ path: String) throws -> String {
      let file = try Self.leaf(path, storage: route[0].record.name, folder: name)
      guard try !listing().contains(where: { $0.name.caseInsensitiveCompare(file) == .orderedSame })
      else { throw POSIXError(.EEXIST) }
      return file
    }

    func digest(_ item: GalaxyItem) throws -> SHA256.Digest {
      var hash = SHA256()
      var bytes = [UInt8](repeating: 0, count: 1_048_576)
      var offset: Int64 = 0
      while UInt64(offset) < item.record.size {
        let got = try bytes.withUnsafeMutableBytes {
          try volume.transfer(item, offset: offset, length: $0.count, buffer: $0)
        }
        guard got > 0 else { throw POSIXError(.EIO) }
        hash.update(data: Data(bytes.prefix(got)))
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
      let file = try newName(path)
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
      receipts[file] = (item.record, expected)
      verified = true
    }

    private func status(_ value: String) {
      try? FileHandle.standardOutput.write(contentsOf: Data("DQ:\(value)\n".utf8))
    }

    func remove(_ path: String) throws {
      let file = try Self.leaf(path, storage: route[0].record.name, folder: name)
      if pending.removeValue(forKey: path) != nil { return }
      guard let (record, hash) = receipts[file], !record.folder,
        try listing().contains(record)
      else { throw POSIXError(.EPERM) }
      let item = try volume.lookup(file, in: folder)
      guard item.record == record, try digest(item) == hash,
        try listing().contains(record)
      else { throw POSIXError(.ESTALE) }
      guard
        delete_trial_file(
          record.storage, folder.record.handle, record.handle,
          record.name, record.size) == 0
      else { throw POSIXError(.EIO) }
      status("deleted")
      receipts.removeValue(forKey: file)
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
      guard let stage = trial.pending[path] else { return -EROFS }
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
      let file = try Trial.leaf(path, storage: trial.route[0].record.name, folder: trial.name)
      return trial.pending[path] != nil || trial.receipts[file] != nil ? 0 : -EROFS
    }
  }
#endif
