// Standalone probe only. No registration, extension bundle or mount.
import Foundation
import FSKit
import CryptoKit

struct Entry {
    let name: String
    let storage: UInt32
    let id: UInt32
    let folder: Bool
    let size: UInt64
}

// The C callback is synchronous and the probe is single-threaded.
private nonisolated(unsafe) var entries = [Entry]()
enum Failure: Error { case unavailable, ambiguous, wrongDevice, invalidData }

func list(_ node: Entry) throws -> [Entry] {
    entries.removeAll()
    guard children(node.storage, node.id, { raw, storage, id, folder, size, _ in
        guard let raw, let name = String(validatingCString: raw) else { return }
        entries.append(Entry(name: name, storage: storage, id: id, folder: folder != 0, size: size))
    }) == 0 else { throw Failure.unavailable }
    return entries
}

final class GalaxyFS: FSUnaryFileSystem, FSUnaryFileSystemOperations {
    let container = FSContainerIdentifier(uuid: UUID())
    func probeResource(resource: FSResource, replyHandler: @escaping (FSProbeResult?, Error?) -> Void) {
        guard let generic = resource as? FSGenericURLResource,
              generic.url.absoluteString == "droidquay://galaxy/" else {
            return replyHandler(.notRecognized, nil)
        }
        replyHandler(.recognized(name: "Galaxy", containerID: container), nil)
    }

    func loadResource(resource: FSResource, options: FSTaskOptions,
                      replyHandler: @escaping (FSVolume?, Error?) -> Void) {
        replyHandler(nil, POSIXError(.ENOTSUP))
    }

    func unloadResource(resource: FSResource, options: FSTaskOptions,
                        replyHandler: @escaping (Error?) -> Void) { replyHandler(nil) }
}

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
              open_mtp() == 0 else { throw Failure.unavailable }
        defer { disconnect_usb() }
        guard vendor_id() == 0x04e8 else { throw Failure.wrongDevice }
        let roots = try list(Entry(name: "", storage: 0, id: 0, folder: true, size: 0))
        guard roots.count == 1 else { throw Failure.ambiguous }
        var node = roots[0]
        for part in ["Download", trial, file] {
            guard node.folder else { throw Failure.invalidData }
            let candidates = try list(node).filter { $0.name == part }
            guard candidates.count == 1 else { throw Failure.ambiguous }
            node = candidates[0]
        }
        guard !node.folder, node.size == 134217799 else { throw Failure.invalidData }
        let source = try FileHandle(forReadingFrom: base.appendingPathComponent("sample.bin"))
        defer { try? source.close() }
        var offset: UInt64 = 0
        var buffer = [UInt8](repeating: 0, count: 1048576)
        var usb = SHA256(), local = SHA256()
        while offset < node.size {
            let count = UInt32(min(UInt64(buffer.count), node.size - offset))
            let got = chunk(node.id, offset, count, &buffer)
            guard got > 0 else { throw Failure.invalidData }
            usb.update(data: Data(buffer.prefix(Int(got))))
            local.update(data: try source.read(upToCount: Int(got)) ?? Data())
            offset += UInt64(got)
        }
        guard usb.finalize() == local.finalize() else { throw Failure.invalidData }
        print("Direct MTP checksum passed:", offset, "bytes")
    }
}
