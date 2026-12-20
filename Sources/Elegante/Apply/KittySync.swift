import AppKit

/// Keeps kitty's colors in step with the wallpaper, by writing the theme file
/// that `kitten themes` manages and asking kitty to reload.
enum KittySync {
    /// kitty's settings, in the order of `Theme.terminal`.
    static let keys = ["background", "foreground", "cursor", "cursor_text_color", "selection_background",
                       "selection_foreground", "url_color", "active_border_color", "inactive_border_color",
                       "active_tab_foreground", "active_tab_background", "inactive_tab_foreground",
                       "inactive_tab_background"] + (0..<16).map { "color\($0)" }
    private static let off = "# elegante-off: "
    private static let backup = ".before-elegante"
    
    /// `ELEGANTE_KITTY_DIR` points tests away from the real one.
    static var directory: URL {
        let path = ProcessInfo.processInfo.environment["ELEGANTE_KITTY_DIR"] ?? "~/.config/kitty"
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    }

    private static var config: URL { directory.appendingPathComponent("kitty.conf").resolvingSymlinksInPath() }
    static var isAvailable: Bool { FileManager.default.fileExists(atPath: config.path) }

    static func apply(_ theme: Theme) throws {
        let original = try String(contentsOf: config, encoding: .utf8)
        var lines = original.components(separatedBy: "\n")

        // The include that `kitten themes` keeps between its markers.
        var target = "current-theme.conf"
        var end = lines.firstIndex { $0.hasPrefix("# END_KITTY_THEME") }
        if let end, let begin = lines[..<end].lastIndex(where: { $0.hasPrefix("# BEGIN_KITTY_THEME") }),
           let include = lines[begin..<end].first(where: { $0.hasPrefix("include ") }) {
            target = String(include.dropFirst("include ".count)).trimmingCharacters(in: .whitespaces)
        } else {
            lines += ["# BEGIN_KITTY_THEME", "include \(target)", "# END_KITTY_THEME", ""]
            end = lines.count - 2
        }
        // Colors set after the include would win over the theme.
        for i in (end! + 1)..<lines.count {
            let word = lines[i].split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            if keys.contains(word) || word == "cursor_text_cursor" { lines[i] = off + lines[i] }
        }

        var text = "# Written by Elegante to match the wallpaper; changes here are replaced.\n## name: \(theme.name)\n\n"
        for (key, color) in zip(keys, theme.terminal) {
            text += key.padding(toLength: 26, withPad: " ", startingAt: 0) + String(format: "#%06x\n", color)
        }
        let file = URL(fileURLWithPath: target, relativeTo: directory).resolvingSymlinksInPath()
        try keepBackup(of: file)
        try text.write(to: file, atomically: true, encoding: .utf8)

        let updated = lines.joined(separator: "\n")
        if updated != original {
            try keepBackup(of: config)
            try updated.write(to: config, atomically: true, encoding: .utf8)
        }
        reload()
    }

    /// Gives back the colors from before the first change.
    static func restore() {
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { return }
        try? text.replacingOccurrences(of: off, with: "").write(to: config, atomically: true, encoding: .utf8)
        let target = directory.appendingPathComponent("current-theme.conf").resolvingSymlinksInPath()
        if let saved = try? Data(contentsOf: URL(fileURLWithPath: target.path + backup)) {
            try? saved.write(to: target, options: .atomic)
        }
        reload()
    }

    private static func keepBackup(of file: URL) throws {
        let copy = file.path + backup
        if FileManager.default.fileExists(atPath: file.path), !FileManager.default.fileExists(atPath: copy) {
            try FileManager.default.copyItem(atPath: file.path, toPath: copy)
        }
    }

    /// SIGUSR1 makes kitty read its configuration again. Only ever sent to the
    /// app itself: a process without a handler would be killed by it.
    private static func reload() {
        guard ProcessInfo.processInfo.environment["ELEGANTE_KITTY_NO_SIGNAL"] == nil else { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: "net.kovidgoyal.kitty")
        where app.executableURL?.lastPathComponent == "kitty" {
            kill(app.processIdentifier, SIGUSR1)
        }
    }
}
