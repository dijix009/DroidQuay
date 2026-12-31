import SwiftUI
import FSKit

@main
struct TestHost: App {
    @State private var status = "Checking extension…"
    var body: some Scene {
        MenuBarExtra("DroidQuay FSKit", systemImage: "externaldrive.badge.checkmark") {
            Text("Galaxy · Read-only").font(.headline)
            Text(status).task { await refresh() }
            Button("Refresh status") { Task { await refresh() } }
            Button("File System Extensions…") {
                _ = FSClient.shared.openFileSystemExtensionsSettings()
            }
            Divider()
            Button("Quit") { NSApplication.shared.terminate(nil) }
        }
    }
    func refresh() async {
        do {
            let modules = try await FSClient.shared.installedExtensions
            let module = modules.first { $0.bundleIdentifier == "org.droidquay.fstest.filesystem" }
            status = module.map { $0.isEnabled ? "Enabled" : "Approval required" } ?? "Not registered"
        } catch { status = "Could not check FSKit" }
    }
}
