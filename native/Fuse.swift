import Foundation
import FSKit

// The foreground, single-threaded FUSE loop owns this session until eject.
nonisolated(unsafe) var drive: GalaxyVolume?

private func withNode(_ path: UnsafePointer<CChar>,
                      _ run: (GalaxyVolume, GalaxyItem) throws -> Int32) -> Int32 {
    guard let drive, let text = String(validatingCString: path) else { return -EIO }
    do {
        var item = drive.root
        for part in text.split(separator: "/") {
            item = try drive.lookup(String(part), in: item)
        }
        return try run(drive, item)
    } catch let error as POSIXError { return -error.code.rawValue }
    catch { return -EIO }
}

@_cdecl("galaxy_stat")
func galaxyStat(_ path: UnsafePointer<CChar>, _ output: UnsafeMutablePointer<stat>) -> Int32 {
    #if DQ_TRIAL
    if let stage = trial?.pending[String(cString: path)] {
        return stage.attributes(output)
    }
    #endif
    return withNode(path) { _, item in
        let a = item.metadata
        var st = stat()
        st.st_ino = a.fileID.rawValue
        st.st_uid = a.uid
        st.st_gid = a.gid
        st.st_nlink = a.type == .directory ? 2 : 1
        st.st_mode = mode_t(a.mode) | mode_t(a.type == .directory ? S_IFDIR : S_IFREG)
        #if DQ_TRIAL
        if let trial, item === trial.folder || trial.directories[String(cString: path)] == item.record.handle { st.st_mode |= 0o200 }
        #endif
        st.st_size = Int64(clamping: a.size)
        st.st_blocks = st.st_size / 512 + (st.st_size % 512 == 0 ? 0 : 1)
        st.st_blksize = 1048576
        st.st_mtimespec = a.modifyTime
        st.st_atimespec = a.accessTime
        st.st_ctimespec = a.changeTime
        st.st_birthtimespec = a.birthTime
        output.pointee = st
        return 0
    }
}

@_cdecl("galaxy_list")
func galaxyList(_ path: UnsafePointer<CChar>, _ state: UnsafeMutableRawPointer, _ offset: Int64) -> Int32 {
    guard offset >= 0 else { return -EINVAL }
    return withNode(path) { volume, item in
        try volume.page(item, start: UInt64(offset), dots: true) { name, _, next in
            emit_name(state, name, Int64(next)) == 0
        }
        return 0
    }
}

@_cdecl("galaxy_read")
func galaxyRead(_ path: UnsafePointer<CChar>, _ buf: UnsafeMutableRawPointer,
                _ offset: Int64, _ count: Int32) -> Int32 {
    guard count >= 0 else { return -EINVAL }
    return withNode(path) { volume, item in
        Int32(try volume.transfer(item, offset: offset, length: Int(count),
                                 buffer: .init(start: buf, count: Int(count))))
    }
}

@main
struct LocalDrive {
    static func main() {
        guard CommandLine.arguments.count == 2 else { exit(64) }
        do { drive = try GalaxyVolume.connect() }
        catch { print("Unlock Galaxy, allow file transfer and close other MTP clients."); exit(1) }
        #if DQ_TRIAL
        do { trial = try Trial(volume: drive!) }
        catch { drive?.closeUSB(); print("Trial folder unavailable"); exit(1) }
        #endif
        let status = mount_galaxy(CommandLine.arguments[1])
        drive?.closeUSB()
        exit(status)
    }
}
