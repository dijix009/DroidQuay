import Foundation
import FSKit

@main
struct Fixture {
  static func main() async throws { try await run() }
  nonisolated static func run() async throws {
    let fs = GalaxyFS()
    let url = FSGenericURLResource(url: URL(string: "droidquay://galaxy/")!)
    let volume = try fs.load(url)
    defer { fs.releaseVolume() }
    precondition(volume.requestedMountOptions.contains(.readOnly))
    let storage = try volume.lookup("Internal", in: volume.root)
    let file = try volume.lookup("café.bin", in: storage)
    var bytes = [UInt8](repeating: 0, count: 100)
    let count = try bytes.withUnsafeMutableBytes {
      try volume.transfer(file, offset: 1 << 32, length: 100, buffer: $0)
    }
    precondition(count == 71 && bytes.prefix(71).allSatisfy { $0 == 1 })
    do {
      _ = try await volume.write(contents: Data([1]), to: file, at: 0)
      fatalError("Unexpected write")
    } catch POSIXError.EROFS {}
    do {
      _ = try fs.load(url)
      fatalError("Unexpected duplicate mount")
    } catch POSIXError.EBUSY {}
    fs.releaseVolume()
    let next = try fs.load(url)
    do {
      _ = try next.lookup("café.bin", in: storage)
      fatalError("Unexpected stale handle")
    } catch POSIXError.ESTALE {}
    print("Offline 4 GiB offset, read-only, exclusive mount and stale handle checks passed")
  }
}
