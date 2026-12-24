import AppKit
import SISRKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        openIncoming(url)
    }

    /// Single-window app: quit when the main window is closed so users aren't left
    /// with a running app and no way to reopen the UI (App Store Guideline 4).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // Dev-only: `SISR.app --open /path` or a bare folder / `.sisrproj` argument.
        // Release builds rely on Open panels / Finder / Dock (security-scoped access).
        if let path = Self.commandLineOpenPath() {
            let url = URL(fileURLWithPath: path)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                self.openIncoming(url)
            }
        }
        #endif
    }

    private func openIncoming(_ url: URL) {
        if url.pathExtension.lowercased() == SISRProjectDocument.fileExtension {
            NotificationCenter.default.post(name: .sisrOpenProjectURL, object: url)
            return
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
              isDir.boolValue
        else { return }
        NotificationCenter.default.post(name: .sisrOpenDirectoryURL, object: url)
    }

    #if DEBUG
    /// `SISR.app --open /path/to/sequence` or a `.sisrproj` file.
    static func commandLineOpenPath() -> String? {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "--open"), args.indices.contains(idx + 1) {
            return args[idx + 1]
        }
        if args.count >= 2 {
            let candidate = args[1]
            if candidate.hasPrefix("-") { return nil }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate, isDirectory: &isDir) {
                if isDir.boolValue { return candidate }
                if URL(fileURLWithPath: candidate).pathExtension.lowercased()
                    == SISRProjectDocument.fileExtension
                {
                    return candidate
                }
            }
        }
        return nil
    }
    #endif
}
