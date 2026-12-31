import CryptoKit
import FSKit
// Standalone probe only. No registration, extension bundle or mount.
import Foundation

enum Failure: Error { case unavailable, ambiguous, invalidData }

@main
struct Probe {
  static func main() throws {
    let fs = GalaxyFS()
    for (url, accepted) in [("droidquay://galaxy/", true), ("droidquay://other/", false)] {
      let resource = FSGenericURLResource(url: URL(string: url)!)
      var matched = false
      fs.probeResource(resource: resource) { result, _ in matched = result?.name == "Galaxy" }
      precondition(matched == accepted)
    }
    print("FSKit probe checks passed")
    guard CommandLine.arguments.contains("--usb") else { return }
    let base = URL(fileURLWithPath: ".venv/trial", isDirectory: true)
    let trial = try String(contentsOf: base.appendingPathComponent("name"), encoding: .utf8)
    let file = try String(contentsOf: base.appendingPathComponent("checkname"), encoding: .utf8)
    guard trial.wholeMatch(of: /DroidQuay-Test-[0-9a-f]{12}/) != nil,
      file.hasPrefix("Transfer-"), file.hasSuffix(".bin"),
      file.count < 128
    else { throw Failure.unavailable }
    let drive = try fs.load(FSGenericURLResource(url: URL(string: "droidquay://galaxy/")!))
    defer { fs.releaseVolume() }
    var roots = [GalaxyItem]()
    try drive.page(drive.root, start: 0, dots: false) { _, child, _ in
      roots.append(child)
      return true
    }
    guard roots.count == 1 else { throw Failure.ambiguous }
    var node = roots[0]
    for part in ["Download", trial, file] {
      let child = try drive.lookup(part, in: node)
      let repeated = try drive.lookup(part.decomposedStringWithCanonicalMapping, in: node)
      precondition(child === repeated && child.metadata.parentID == node.metadata.fileID)
      node = child
    }
    let size = node.metadata.size
    guard FSActivateResult(rootItem: drive.root) != nil,
      FSLookupItemResult(
        foundItem: node, itemName: FSFileName(string: file), itemAttributes: node.metadata) != nil,
      FSGetAttributesResult(attributes: node.metadata) != nil,
      FSReadFileResult(bytesRead: 1, itemAttributes: node.metadata) != nil
    else { throw Failure.invalidData }
    print("FSKit result construction passed")
    guard node.metadata.type == .file, size == 134_217_799 else { throw Failure.invalidData }
    let folder = try drive.lookup(trial, in: drive.lookup("Download", in: roots[0]))
    var cookie: UInt64 = 0
    var found = 0
    repeat {
      let old = cookie
      try drive.page(folder, start: old, dots: true) { _, child, next in
        if child === node { found += 1 }
        cookie = next
        return false
      }
      if old == cookie { break }
    } while true
    precondition(found == 1)
    print("Volume identity, Unicode lookup, attributes and paging passed")
    let source = try FileHandle(forReadingFrom: base.appendingPathComponent("sample.bin"))
    defer { try? source.close() }
    var offset: UInt64 = 0
    var buffer = [UInt8](repeating: 0, count: 1_048_576)
    var usb = SHA256()
    var local = SHA256()
    while offset < size {
      let count = UInt32(min(UInt64(buffer.count), size - offset))
      let got = try buffer.withUnsafeMutableBytes {
        try drive.transfer(node, offset: Int64(offset), length: Int(count), buffer: $0)
      }
      guard got > 0 else { throw Failure.invalidData }
      usb.update(data: Data(buffer.prefix(Int(got))))
      local.update(data: try source.read(upToCount: Int(got)) ?? Data())
      offset += UInt64(got)
    }
    guard usb.finalize() == local.finalize() else { throw Failure.invalidData }
    let eof = try buffer.withUnsafeMutableBytes {
      try drive.transfer(node, offset: Int64(size), length: 10, buffer: $0)
    }
    precondition(eof == 0)
    let tail = try buffer.withUnsafeMutableBytes {
      try drive.transfer(node, offset: Int64(size) - 71, length: 1024, buffer: $0)
    }
    try source.seek(toOffset: size - 71)
    guard tail == 71, try source.read(upToCount: 71) == Data(buffer.prefix(tail)) else {
      throw Failure.invalidData
    }
    fs.releaseVolume()
    do {
      _ = try drive.lookup(file, in: folder)
      throw Failure.invalidData
    } catch POSIXError.ESTALE {}
    print("EOF and stale handle checks passed")
    print("Direct MTP checksum passed:", offset, "bytes")
  }
}
