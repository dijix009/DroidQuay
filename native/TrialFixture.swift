import Foundation

@main
struct TrialFixture {
  static func main() throws {
    let volume = try GalaxyVolume.connect()
    defer { volume.closeUSB() }
    trial = try Trial(volume: volume)
    trial!.recoveryRoot = Bundle.main.bundleURL.appendingPathComponent("Recovery")
    let dir = "/Internal/Download/DroidQuay-Test-123456789abc/"
    for path in [
      "/Internal/Download/other", dir + "../file", dir + "folder/a",
      dir + ".hidden", dir + "bad:name", dir + "existing", dir + "EXISTING",
    ] {
      precondition(createStage(path) < 0)
      precondition(removeUpload(path) < 0)
    }
    precondition(createDirectory(dir + "new") == 0)
    precondition(createStage(dir + "new/child") == 0)
    precondition(removeDirectory(dir + "new") == -ENOTEMPTY)
    precondition(removeUpload(dir + "new/child") == 0)
    precondition(removeDirectory(dir + "new") == 0)
    precondition(removeDirectory(dir + "new") == -EPERM)
    let name = dir + "cafe\u{301}"
    precondition(createStage(name) == 0)
    precondition(finishStage(name) == 0)  // FSKit closes CREATE before OPEN
    precondition(writeStage(name, "abc", 3, 0) == 3)
    precondition(finishStage(name) == 0)
    precondition(createStage(name) == -EEXIST)
    precondition(renameUpload(name, dir + "EXISTING") == -EEXIST)
    precondition(renameUpload(name, "/Internal/other") == -EROFS)
    precondition(renameUpload(dir + "existing", dir + "other") == -EPERM)
    let recovery = trial!.recoveryRoot
    trial!.recoveryRoot = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/TrialFolder/invalid")
    precondition(removeUpload(name) < 0)
    precondition(createStage(name) == -EEXIST)
    trial!.recoveryRoot = recovery
    precondition(removeUpload(name) == 0)
    precondition(removeUpload(name) == -EPERM)
    print("Trial scope, collisions, upload verification and delete guards passed")
  }
}
