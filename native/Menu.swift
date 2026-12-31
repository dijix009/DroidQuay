import SwiftUI
import AppKit

@MainActor
final class Galaxy: ObservableObject {
    @Published var state = "Waiting for Galaxy"
    @Published var mounted = false
    @Published var capacity: Int64 = 0
    @Published var available: Int64 = 0
    @Published var running = false
    private var process: Process?
    private var closing = false
    private let repo = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
    let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/DroidQuay/Galaxy")
    lazy var trial: String? = {
        guard let value = try? String(contentsOf: repo.appendingPathComponent(".venv/trial/name"), encoding: .utf8),
              value.wholeMatch(of: /DroidQuay-Test-[0-9a-f]{12}/) != nil else { return nil }
        return value
    }()

    func start() {
        guard process == nil else { return }
        let task = Process()
        let pipe = Pipe()
        task.executableURL = repo.appendingPathComponent(".venv/bin/python")
        task.currentDirectoryURL = repo
        task.arguments = ["-u", "galaxy.py"] + (trial.map { ["--trial", $0] } ?? [])
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.process = nil
                self.running = false
                self.mounted = false
                self.state = "Stopped"
                if self.closing { NSApp.terminate(nil) }
            }
        }
        do {
            try task.run()
            process = task
            running = true
            state = "Waiting for Galaxy"
            Task {
                do {
                    for try await line in pipe.fileHandleForReading.bytes.lines {
                        guard process === task else { break }
                        receive(line)
                    }
                } catch { if process === task { state = "Status unavailable" } }
            }
        } catch { state = "Could not launch bridge" }
    }

    func receive(_ line: String) {
        let parts = line.split(separator: " ")
        if parts.count == 3 && parts[0] == "Capacity" {
            capacity = Int64(parts[1]) ?? 0
            available = Int64(parts[2]) ?? 0
        } else if line == "Galaxy mounted" {
            mounted = true
            state = "Connected via USB"
        } else if line == "Galaxy detached" || line == "Ejected" {
            mounted = false
            state = line == "Ejected" ? "Ejected · reconnect USB" : "Waiting for Galaxy"
        } else if line.hasPrefix("Close open") {
            state = "Close open files to eject"
        } else if line.hasPrefix("No shared") || line.hasPrefix("Test folder") {
            state = "Unlock phone and check access"
        } else if line.hasPrefix("Mount failed") || line.hasPrefix("Cannot open") {
            state = "Connection failed · retrying"
        }
    }

    func open(_ folder: Bool) {
        guard mounted, isMount(root.path) else { return }
        var url = root
        if folder, let trial {
            guard let volume = try? FileManager.default.contentsOfDirectory(at: root,
                includingPropertiesForKeys: nil, options: .skipsHiddenFiles).first else { return }
            url = volume.appendingPathComponent("Download").appendingPathComponent(trial)
        }
        NSWorkspace.shared.open(url)
    }

    func stop(quit: Bool = false) {
        closing = quit
        if let process, process.isRunning {
            state = "Ejecting…"
            process.terminate()
        } else if quit { NSApp.terminate(nil) }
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
                Button { device.open(false) } label: {
                    Label("Open Galaxy in Finder", systemImage: "folder").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).controlSize(.large)
                if device.trial != nil {
                    Button("Open Test Folder") { device.open(true) }
                    Text("New files only in the test folder. All other folders are read-only.").font(.caption)
                } else { Text("Read-only").font(.caption) }
            }
            Divider()
            Text("DroidQuay  ·  Local WebDAV").font(.caption).foregroundStyle(.secondary)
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
