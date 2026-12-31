import SwiftUI
import AppKit
import IOKit

// Keep only the transient IORegistry entry ID. Do not retain phone identifiers.
func samsungSession() -> UInt64? {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(iterator) }
    var match: UInt64?
    while true {
        let device = IOIteratorNext(iterator)
        if device == 0 { break }
        defer { IOObjectRelease(device) }
        let vendor = IORegistryEntryCreateCFProperty(device, "idVendor" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
        guard vendor?.intValue == 0x04e8 else { continue }
        var id: UInt64 = 0
        guard match == nil, IORegistryEntryGetRegistryEntryID(device, &id) == KERN_SUCCESS else { return nil }
        match = id
    }
    return match
}

@MainActor
final class Galaxy: ObservableObject {
    @Published var state = "Waiting for Galaxy"
    @Published var transfer = ""
    let trialFolder = Bundle.main.url(forResource: "TrialFolder", withExtension: nil)
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    @Published var mounted = false
    @Published var capacity: Int64 = 0
    @Published var available: Int64 = 0
    @Published var running = false
    let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DroidQuay/Galaxy")
    private var child: Process?
    private var session: UInt64?
    private var ejected: UInt64?
    private var quitting = false
    private var ejecting = false
    private var watcher: Task<Void, Never>?

    func start() {
        guard !running else { return }
        running = true
        ejected = nil
        watcher = Task {
            while !Task.isCancelled {
                check()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func check() {
        let current = samsungSession()
        if child != nil {
            if current != session || !running { eject(); return }
            if !mounted && isMount(root.path) {
                mounted = true
                state = "Connected via USB"
                if let info = try? FileManager.default.attributesOfFileSystem(forPath: root.path) {
                    capacity = (info[.systemSize] as? NSNumber)?.int64Value ?? 0
                    available = (info[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
                }
                NSWorkspace.shared.open(root)
            }
            return
        }
        guard running else { return }
        guard let current else {
            ejected = nil
            state = "Waiting for Galaxy"
            return
        }
        guard ejected != current else { return }
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            guard !isMount(root.path), root.resolvingSymlinksInPath().path == root.path,
                  try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty else {
                state = "Mount folder in use"
                return
            }
            let task = Process()
            task.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/GalaxyDrive")
            task.arguments = [root.path]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            task.terminationHandler = { [weak self] task in
                Task { @MainActor in
                    guard let self, self.child === task else { return }
                    if self.mounted && self.running && self.session == samsungSession() {
                        self.ejected = self.session
                        self.state = "Ejected · reconnect USB"
                    } else {
                        self.state = self.running ? "Check USB file transfer and macFUSE" : "Stopped"
                    }
                    self.child = nil
                    self.mounted = false
                    self.ejecting = false
                    if self.quitting { NSApp.terminate(nil) }
                }
            }
            state = "Connecting…"
            try task.run()
            session = current
            child = task
            transfer = ""
            Task {
                do {
                    for try await line in pipe.fileHandleForReading.bytes.lines {
                        guard child === task else { break }
                        switch line {
                        case "DQ:send": transfer = "Sending and verifying…"
                        case "DQ:verified": transfer = "Upload verified on Galaxy"
                        case "DQ:failed": transfer = "Upload failed · keep your original"
                        case "DQ:deleted": transfer = "Recovery copy saved on Mac"
                        default: break
                        }
                    }
                } catch { }
            }
        } catch { state = "Cannot start drive" }
    }

    private func eject() {
        guard let child, !ejecting else { return }
        if !isMount(root.path) {
            if child.isRunning { child.terminate() }
            return
        }
        ejecting = true
        state = "Ejecting…"
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/sbin/umount")
        command.arguments = [root.path]
        command.terminationHandler = { [weak self] command in
            Task { @MainActor in
                guard let self, self.child === child else { return }
                if command.terminationStatus != 0 {
                    self.ejecting = false
                    self.state = "Close files and retry eject"
                }
            }
        }
        do { try command.run() }
        catch { ejecting = false; state = "Could not eject" }
    }

    func openTrial() {
        guard let trialFolder, mounted, isMount(root.path),
              let storage = try? FileManager.default.contentsOfDirectory(at: root,
                includingPropertiesForKeys: nil, options: .skipsHiddenFiles).first else { return }
        NSWorkspace.shared.open(storage.appendingPathComponent("Download").appendingPathComponent(trialFolder))
    }

    func open() {
        if mounted && isMount(root.path) { NSWorkspace.shared.open(root) }
    }

    func stop(quit: Bool = false) {
        quitting = quit
        running = false
        watcher?.cancel()
        if child != nil { eject() }
        else if quit { NSApp.terminate(nil) }
        else { state = "Stopped" }
    }
}

func isMount(_ path: String) -> Bool {
    var info = stat()
    var parent = stat()
    return stat(path, &info) == 0 && stat(path + "/..", &parent) == 0 && info.st_dev != parent.st_dev
}

struct Panel: View {
    @ObservedObject var device: Galaxy
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "smartphone").font(.largeTitle).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Samsung Galaxy").font(.headline)
                    HStack(spacing: 5) {
                        Circle().fill(device.mounted ? Color.green : .secondary).frame(width: 7, height: 7)
                        Text(device.state).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if device.mounted {
                if device.capacity > 0 && device.available <= device.capacity {
                    ProgressView(value: Double(device.capacity - device.available), total: Double(device.capacity)) {
                        Text("\(device.available.formatted(.byteCount(style: .file))) free of \(device.capacity.formatted(.byteCount(style: .file)))").font(.caption)
                    }
                }
                Button { device.open() } label: {
                    Label("Open Galaxy in Finder", systemImage: "folder").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                if device.trialFolder != nil {
                    Button("Open Test Folder") { device.openTrial() }
                    Text("Only the test folder accepts new files. Deleted uploads are backed up on this Mac. Only current-session uploads can be changed.")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    if !device.transfer.isEmpty { Text(device.transfer).font(.callout) }
                } else { Text("Read-only").font(.caption) }
            }
            if device.trialFolder != nil {
                    Button("Open Recovery Folder") {
                        let url = device.root.deletingLastPathComponent().appendingPathComponent("Recovery")
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                        NSWorkspace.shared.open(url)
                    }
            }
            Divider()
            Text("DroidQuay  ·  macFUSE · FSKit").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(device.running ? "Stop & Eject" : "Connect") {
                    if device.running { device.stop() } else { device.start() }
                }
                Spacer()
                Button("Quit") { device.stop(quit: true) }
            }
        }.padding(18).frame(width: 310)
    }
}

@main
struct DroidQuay: App {
    @StateObject private var device: Galaxy
    init() {
        let model = Galaxy()
        _device = StateObject(wrappedValue: model)
        model.start()
    }
    var body: some Scene {
        MenuBarExtra("DroidQuay", systemImage: device.mounted ? "externaldrive.fill" : "smartphone") {
            Panel(device: device)
        }.menuBarExtraStyle(.window)
    }
}
