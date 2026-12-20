import AppKit
import ServiceManagement

/// Getting the app into Applications, and starting it at login.
enum Installer {
    /// True for a downloaded copy run from somewhere else: the disk image,
    /// Downloads, or the read-only place macOS translocates it to.
    static var shouldMove: Bool {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app"), !path.hasPrefix("/Applications/") else { return false }
        return path.contains("/AppTranslocation/") || path.hasPrefix("/Volumes/")
            || getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) > 0
    }

    /// Copies the app to /Applications, opens that copy and quits this one.
    static func move() throws {
        let files = FileManager.default
        let target = URL(fileURLWithPath: "/Applications/Elegante.app")
        if files.fileExists(atPath: target.path) { try files.trashItem(at: target, resultingItemURL: nil) }
        try files.copyItem(at: Bundle.main.bundleURL, to: target)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: target, configuration: configuration) { _, error in
            DispatchQueue.main.async {
                if let error { NSAlert(error: error).runModal() } else { NSApp.terminate(nil) }
            }
        }
    }

    static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }

    /// False if macOS refused.
    @discardableResult
    static func setOpensAtLogin(_ on: Bool) -> Bool {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return true
        } catch {
            NSLog("Elegante: could not change the login item: %@", error.localizedDescription)
            return false
        }
    }
}
