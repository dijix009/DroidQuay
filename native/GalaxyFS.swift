import FSKit
import Foundation

final class GalaxyFS: FSUnaryFileSystem, FSUnaryFileSystemOperations {
  private let lock = NSLock()
  private var active: GalaxyVolume?
  let container = FSContainerIdentifier(uuid: UUID())
  func probeResource(resource: FSResource, replyHandler: @escaping (FSProbeResult?, Error?) -> Void)
  {
    guard let generic = resource as? FSGenericURLResource,
      generic.url.absoluteString == "droidquay://galaxy/"
    else {
      return replyHandler(.notRecognized, nil)
    }
    replyHandler(.usableButLimited(name: "Galaxy", containerID: container), nil)
  }

  func loadResource(
    resource: FSResource, options: FSTaskOptions,
    replyHandler: @escaping (FSVolume?, Error?) -> Void
  ) {
    do { replyHandler(try load(resource), nil) } catch { replyHandler(nil, error) }
  }

  func load(_ resource: FSResource) throws -> GalaxyVolume {
    guard let generic = resource as? FSGenericURLResource,
      generic.url.absoluteString == "droidquay://galaxy/"
    else { throw POSIXError(.EINVAL) }
    return try lock.withLock {
      guard active == nil else { throw POSIXError(.EBUSY) }
      let drive = try GalaxyVolume.connect()
      active = drive
      return drive
    }
  }

  func releaseVolume() {
    lock.withLock {
      active?.closeUSB()
      active = nil
    }
  }

  func unloadResource(
    resource: FSResource, options: FSTaskOptions,
    replyHandler: @escaping (Error?) -> Void
  ) {
    releaseVolume()
    replyHandler(nil)
  }

  deinit { releaseVolume() }
}
