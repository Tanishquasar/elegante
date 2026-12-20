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

    /// Copies the app to /Applications, then quits and opens that copy.
    static func move() throws {
        try install(Bundle.main.bundleURL, at: URL(fileURLWithPath: "/Applications/Elegante.app"))
        // Opened once this one has gone: macOS refuses while the old one runs.
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/bin/sh")
        opener.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.2; done; open /Applications/Elegante.app",
                            String(ProcessInfo.processInfo.processIdentifier)]
        try opener.run()
        NSApp.terminate(nil)
    }

    /// Copies `source` over `target`, which may be the very app macOS is running
    /// from a translocated copy: so the new one is complete before the old one
    /// goes. The copy loses its quarantine mark, or macOS would translocate it
    /// again; the person has already let this app open.
    static func install(_ source: URL, at target: URL) throws {
        let files = FileManager.default
        let staging = target.deletingLastPathComponent().appendingPathComponent(".Elegante-installing.app")
        try? files.removeItem(at: staging)
        try files.copyItem(at: source, to: staging)
        let inside = files.enumerator(at: staging, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for url in [staging] + inside { removexattr(url.path, "com.apple.quarantine", XATTR_NOFOLLOW) }
        if files.fileExists(atPath: target.path) { try files.trashItem(at: target, resultingItemURL: nil) }
        try files.moveItem(at: staging, to: target)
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
