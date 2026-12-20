import AppKit

/// Keeps one terminal's colors in step with the wallpaper. Each terminal gets a
/// colors file of Élégante's own, plus the least its config needs to read it.
/// Everything added there is marked, so turning this off takes it out again.
enum Terminal: String, CaseIterable {
    case kitty, ghostty, alacritty, wezterm, iterm

    var title: String {
        ["kitty": "kitty", "ghostty": "Ghostty", "alacritty": "Alacritty", "wezterm": "WezTerm", "iterm": "iTerm2"][rawValue]!
    }

    /// What choosing it does, for under the menu.
    var note: String {
        switch self {
        case .kitty: return "Edits kitty.conf and keeps a backup"
        case .ghostty: return "Adds one line to your Ghostty config"
        case .alacritty: return "Imports a colors file into alacritty.toml"
        case .wezterm: return "Adds two lines to wezterm.lua"
        case .iterm: return "Then make the Élégante profile your default in iTerm2"
        }
    }

    private var bundleID: String {
        ["kitty": "net.kovidgoyal.kitty", "ghostty": "com.mitchellh.ghostty", "alacritty": "org.alacritty",
         "wezterm": "com.github.wez.wezterm", "iterm": "com.googlecode.iterm2"][rawValue]!
    }

    /// Installed, or set up before. kitty needs its config to exist.
    var isAvailable: Bool {
        if self == .kitty { return KittySync.isAvailable }
        if Self.sandbox != nil { return true }
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil { return true }
        return configs.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var available: [Terminal] { allCases.filter(\.isAvailable) }

    // MARK: - Choosing

    private static let queue = DispatchQueue(label: "elegante.terminal", qos: .userInitiated)

    /// Makes `new` the terminal that follows along, giving the one before it
    /// back its colors. `failed` is called on the main thread.
    static func choose(_ new: Terminal?, failed: @escaping (Error) -> Void = { _ in }) {
        let old = Settings.terminal
        guard new != old else { return }
        Settings.terminal = new
        queue.async {
            old?.restore()
            guard new != nil else { return }
            DispatchQueue.main.async {
                if let url = NSScreen.main.flatMap({ NSWorkspace.shared.desktopImageURL(for: $0) }) {
                    match(url) { error in
                        // Left chosen, it would fail again at every change.
                        Settings.terminal = nil
                        failed(error)
                    }
                }
            }
        }
    }

    /// Themes the chosen terminal after the picture just set: a themed one gets
    /// its own scheme, any other the closest of the popular ones.
    static func match(_ wallpaper: URL, failed: @escaping (Error) -> Void = { _ in }) {
        guard let terminal = Settings.terminal, terminal.isAvailable else { return }
        queue.async {
            autoreleasepool {
                let picked = ThemedWallpapers.origin(of: wallpaper).theme.flatMap { $0.terminal.isEmpty ? nil : $0 }
                guard let theme = picked ?? KittyMatch.ranked(wallpaper).first else { return }
                do {
                    try terminal.apply(theme)
                } catch {
                    NSLog("Elegante: could not theme %@: %@", terminal.title, error.localizedDescription)
                    DispatchQueue.main.async { failed(error) }
                }
            }
        }
    }

    // MARK: - Files

    private static let mark = "elegante"
    private static let off = "# elegante-off: "

    /// `ELEGANTE_TERMINAL_HOME` stands in for the home folder, so tests stay away
    /// from real configs.
    private static var sandbox: URL? {
        ProcessInfo.processInfo.environment["ELEGANTE_TERMINAL_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private static var home: URL { sandbox ?? FileManager.default.homeDirectoryForCurrentUser }

    private static var dotConfig: URL {
        if sandbox == nil, let path = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return home.appendingPathComponent(".config")
    }

    /// Where the terminal looks for its config, the one to edit first.
    private var configs: [URL] {
        let dot = Self.dotConfig, support = Self.home.appendingPathComponent("Library/Application Support")
        switch self {
        case .kitty: return []
        case .ghostty: // the last one loaded first
            return [support.appendingPathComponent("com.mitchellh.ghostty/config.ghostty"),
                    support.appendingPathComponent("com.mitchellh.ghostty/config"),
                    dot.appendingPathComponent("ghostty/config.ghostty"), dot.appendingPathComponent("ghostty/config")]
        case .alacritty:
            return [dot.appendingPathComponent("alacritty/alacritty.toml"), dot.appendingPathComponent("alacritty.toml"),
                    Self.home.appendingPathComponent(".alacritty.toml")]
        case .wezterm:
            return [dot.appendingPathComponent("wezterm/wezterm.lua"), Self.home.appendingPathComponent(".wezterm.lua")]
        case .iterm: return []
        }
    }

    private var colorsFile: URL {
        switch self {
        case .kitty: return KittySync.directory.appendingPathComponent("current-theme.conf")
        case .ghostty: return Self.dotConfig.appendingPathComponent("ghostty/elegante-colors")
        case .alacritty: return Self.dotConfig.appendingPathComponent("alacritty/elegante.toml")
        case .wezterm: return Self.dotConfig.appendingPathComponent("wezterm/colors/elegante.toml")
        case .iterm: return Self.home.appendingPathComponent("Library/Application Support/iTerm2/DynamicProfiles/elegante.json")
        }
    }

    /// The config to edit, symlinks followed, so a dotfiles setup stays linked.
    private var config: URL {
        let found = configs.first { FileManager.default.fileExists(atPath: $0.path) }
        let fallback = self == .ghostty ? configs.last! : configs[0]
        return (found ?? fallback).resolvingSymlinksInPath()
    }

    private static func write(_ text: String, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Writes the config if it changed, keeping the first original beside it.
    private static func save(_ text: String, over original: String, at file: URL) throws {
        guard text != original else { return }
        let copy = file.path + ".before-elegante"
        if FileManager.default.fileExists(atPath: file.path), !FileManager.default.fileExists(atPath: copy) {
            try FileManager.default.copyItem(atPath: file.path, toPath: copy)
        }
        try write(text, to: file)
    }

    private static func read(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }

    // MARK: - Applying

    func apply(_ theme: Theme) throws {
        guard self != .kitty else { return try KittySync.apply(theme) }
        // Indices into `KittySync.keys`.
        let c = theme.terminal.map { String(format: "#%06x", $0) }
        guard c.count == KittySync.keys.count else { return }
        let ansi = Array(c[13..<29])
        let header = "Written by Elegante to match the wallpaper (\(theme.name)); changes here are replaced."
        let file = colorsFile
        switch self {
        case .kitty: break
        case .ghostty:
            var text = "# \(header)\nbackground = \(c[0])\nforeground = \(c[1])\ncursor-color = \(c[2])\n"
                + "cursor-text = \(c[3])\nselection-background = \(c[4])\nselection-foreground = \(c[5])\n"
            for (i, color) in ansi.enumerated() { text += "palette = \(i)=\(color)\n" }
            try Self.write(text, to: file)
            let config = config, before = Self.read(config)
            if !before.contains(file.path) {
                // Included files are read last, so they win over the config's own colors.
                let line = "config-file = ?\(file.path)"
                let after = before + (before.isEmpty || before.hasSuffix("\n") ? "" : "\n")
                    + "# Added by Elegante\n\(line)\n"
                try Self.save(after, over: before, at: config)
            }
            reloadGhostty()
        case .alacritty:
            let names = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]
            var text = "# \(header)\n[colors.primary]\nbackground = \"\(c[0])\"\nforeground = \"\(c[1])\"\n"
                + "[colors.cursor]\ncursor = \"\(c[2])\"\ntext = \"\(c[3])\"\n"
                + "[colors.selection]\nbackground = \"\(c[4])\"\ntext = \"\(c[5])\"\n"
            for (table, from) in [("normal", 0), ("bright", 8)] {
                text += "[colors.\(table)]\n" + names.enumerated().map { "\($1) = \"\(ansi[from + $0])\"\n" }.joined()
            }
            // First, so it is there for Alacritty to watch.
            try Self.write(text, to: file)
            let config = config, before = Self.read(config)
            try Self.save(Self.importing(file.path, into: before), over: before, at: config)
        case .wezterm:
            func list(_ colors: ArraySlice<String>) -> String { colors.map { "\"\($0)\"" }.joined(separator: ", ") }
            let text = "# \(header)\n[colors]\nforeground = \"\(c[1])\"\nbackground = \"\(c[0])\"\n"
                + "cursor_bg = \"\(c[2])\"\ncursor_fg = \"\(c[3])\"\ncursor_border = \"\(c[2])\"\n"
                + "selection_bg = \"\(c[4])\"\nselection_fg = \"\(c[5])\"\n"
                + "ansi = [\(list(ansi[0..<8]))]\nbrights = [\(list(ansi[8..<16]))]\n[metadata]\nname = \"elegante\"\n"
            try Self.write(text, to: file)
            let config = config, before = Self.read(config)
            if !before.contains("-- \(Self.mark)") {
                try Self.save(try Self.lua(before, watching: file.path), over: before, at: config)
            }
        case .iterm:
            func color(_ value: UInt32) -> [String: Any] {
                ["Color Space": "sRGB", "Alpha Component": 1, "Red Component": Double(value >> 16 & 255) / 255,
                 "Green Component": Double(value >> 8 & 255) / 255, "Blue Component": Double(value & 255) / 255]
            }
            let t = theme.terminal
            var profile: [String: Any] = ["Name": "Élégante", "Guid": "8F2C6E1A-5B1D-4A7B-9C31-2E9D7A4C1B60",
                                          "Use Separate Colors for Light and Dark Mode": false,
                                          "Foreground Color": color(t[1]), "Background Color": color(t[0]),
                                          "Cursor Color": color(t[2]), "Cursor Text Color": color(t[3]),
                                          "Selection Color": color(t[4]), "Selected Text Color": color(t[5])]
            for i in 0..<16 { profile["Ansi \(i) Color"] = color(t[13 + i]) }
            let data = try JSONSerialization.data(withJSONObject: ["Profiles": [profile]], options: [.prettyPrinted, .sortedKeys])
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Atomic: a half-written file there stops iTerm2 reading any of them.
            try data.write(to: file, options: .atomic)
        }
    }

    /// Takes out what was added and gives back what was set aside.
    func restore() {
        if self == .kitty { return KittySync.restore() }
        for url in configs {
            let file = url.resolvingSymlinksInPath()
            guard let before = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var text = before
            // An entry put into an existing list comes out with its line breaks.
            if self == .alacritty {
                text = text.replacingOccurrences(of: #"\n  (, )?"[^"\n]*elegante\.toml" # elegante\n"#, with: "",
                                                 options: .regularExpression)
            }
            var lines = text.components(separatedBy: "\n")
            if self == .ghostty {
                let ours = colorsFile.path
                lines.removeAll { $0.contains(ours) || $0 == "# Added by Elegante" }
            } else {
                let tail = self == .wezterm ? "-- \(Self.mark)" : "# \(Self.mark)"
                lines.removeAll { $0.hasSuffix(tail) }
            }
            let after = lines.joined(separator: "\n").replacingOccurrences(of: Self.off, with: "")
            if after != before { try? Self.write(after, to: file) }
        }
        try? FileManager.default.removeItem(at: colorsFile)
        if self == .ghostty { reloadGhostty() }
    }

    // MARK: - Editing configs

    /// alacritty.toml with `path` as its last import. The file's own colors would
    /// win over an import, so they're set aside. Added lines end in "# elegante".
    static func importing(_ path: String, into config: String) -> String {
        var lines = config.components(separatedBy: "\n")
        var inColors = false
        for i in lines.indices {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { inColors = line.hasPrefix("[colors") || line.hasPrefix("[[colors") }
            let dotted = line.hasPrefix("colors.") || line.hasPrefix("colors =") || line.hasPrefix("colors=")
            if (inColors || dotted), !line.isEmpty, !line.hasPrefix("#") { lines[i] = off + lines[i] }
        }
        var text = lines.joined(separator: "\n")
        guard !text.contains("\"\(path)\"") else { return text }
        let quoted = "\"\(path)\""
        if let found = text.range(of: #"(?m)^[ \t]*(general\.)?import[ \t]*=[ \t]*\["#, options: .regularExpression),
           let end = text[found.upperBound...].firstIndex(of: "]") {
            let inside = text[found.upperBound..<end].components(separatedBy: "\n")
                .map { $0.components(separatedBy: "#")[0] }.joined().trimmingCharacters(in: .whitespaces)
            let comma = inside.isEmpty || inside.hasSuffix(",") ? "" : ", "
            text.insert(contentsOf: "\n  \(comma)\(quoted) # \(mark)\n", at: end)
        } else if let header = text.range(of: #"(?m)^[ \t]*\[general\][^\n]*"#, options: .regularExpression) {
            text.insert(contentsOf: "\nimport = [\(quoted)] # \(mark)", at: header.upperBound)
        } else if text.range(of: #"(?m)^[ \t]*general\."#, options: .regularExpression) != nil {
            text = "general.import = [\(quoted)] # \(mark)\n" + text
        } else {
            text += (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + "[general] # \(mark)\nimport = [\(quoted)] # \(mark)\n"
        }
        return text
    }

    struct Unsupported: LocalizedError {
        var errorDescription: String? {
            "Élégante couldn't edit this wezterm.lua because it doesn't end with \"return config\". Add these two lines yourself. Inside the table it returns:\n\ncolor_scheme = 'elegante',\n\nAbove the return, so colors reload live:\n\nrequire('wezterm').add_to_config_reload_watch_list(require('wezterm').config_dir .. '/colors/elegante.toml')"
        }
    }

    /// wezterm.lua with the scheme chosen just before it returns its config.
    static func lua(_ config: String, watching path: String) throws -> String {
        var lines = config.isEmpty
            ? ["local wezterm = require 'wezterm'", "local config = wezterm.config_builder()", "return config", ""]
            : config.components(separatedBy: "\n")
        guard let at = lines.lastIndex(where: {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !line.hasPrefix("--")
        }), let found = lines[at].range(of: #"^return[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]*$"#, options: .regularExpression)
        else { throw Unsupported() }
        let name = lines[at][found].dropFirst("return".count).trimmingCharacters(in: .whitespaces)
        let quoted = path.replacingOccurrences(of: "'", with: "\\'")
        lines.insert(contentsOf: ["\(name).color_scheme = 'elegante' -- \(mark)",
                                  "require('wezterm').add_to_config_reload_watch_list('\(quoted)') -- \(mark)"], at: at)
        return lines.joined(separator: "\n")
    }

    /// Ghostty reloads on SIGUSR2 from 1.2; an older one would be killed by it.
    private func reloadGhostty() {
        guard Self.sandbox == nil else { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        where app.executableURL?.lastPathComponent == "ghostty" {
            guard let url = app.bundleURL,
                  let version = Bundle(url: url)?.infoDictionary?["CFBundleShortVersionString"] as? String,
                  version.compare("1.2", options: .numeric) != .orderedAscending else { continue }
            kill(app.processIdentifier, SIGUSR2)
        }
    }
}
