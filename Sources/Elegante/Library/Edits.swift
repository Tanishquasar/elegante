import Foundation

/// What each wallpaper was last given: the palette it wears, and the studio
/// adjustments made on each palette. Kept in the preferences by path, so the
/// image files are never touched.
enum Edits {
    private struct Entry: Codable {
        /// The palette last applied; nil for the picture's own colors.
        var theme: String?
        /// Adjustments by palette id, "" for none.
        var looks: [String: Look] = [:]
        var isEmpty: Bool { theme == nil && looks.isEmpty }
    }

    private static let key = "edits"
    private static var entries: [String: Entry] = UserDefaults.standard.data(forKey: key)
        .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]

    /// The wallpaper as it was last applied.
    static func wallpaper(_ url: URL) -> Wallpaper {
        let theme = entries[url.path]?.theme.flatMap(Theme.named)
        return Wallpaper(url: url, theme: theme, look: look(url, theme))
    }

    static func look(_ url: URL, _ theme: Theme?) -> Look {
        entries[url.path]?.looks[theme?.id ?? ""] ?? .neutral
    }

    static func remembered(_ url: URL, _ theme: Theme?) -> Look? {
        entries[url.path]?.looks[theme?.id ?? ""]
    }

    /// Keeps the adjustments made on a palette; neutral ones are forgotten.
    static func keep(_ url: URL, _ theme: Theme?, _ look: Look) {
        change(url) { $0.looks[theme?.id ?? ""] = look.isNeutral ? nil : look }
    }

    /// The same, and this palette is now the wallpaper's own.
    static func choose(_ url: URL, _ theme: Theme?, _ look: Look) {
        change(url) {
            $0.theme = theme?.id
            $0.looks[theme?.id ?? ""] = look.isNeutral ? nil : look
        }
    }

    static func forgetAll() {
        entries = [:]
        UserDefaults.standard.removeObject(forKey: key)
    }

    private static func change(_ url: URL, _ body: (inout Entry) -> Void) {
        var entry = entries[url.path] ?? Entry()
        body(&entry)
        entries[url.path] = entry.isEmpty ? nil : entry
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: key) }
    }
}
