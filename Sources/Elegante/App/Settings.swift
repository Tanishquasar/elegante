import AppKit
import Carbon.HIToolbox

enum PickerStyle: String, CaseIterable {
    case fan, strip, depth, collection, wall, cards
    var title: String { rawValue.capitalized }

    /// Nil for the fan, which isn't made of cards.
    var cardLayout: CardLayout? {
        switch self {
        case .fan: return nil
        case .strip: return StripCards()
        case .depth: return DepthCards()
        case .collection: return CollectionCards()
        case .wall: return WallCards()
        case .cards: return HandCards()
        }
    }
}

struct HotKeyCombo: Equatable {
    var keyCode: UInt32
    /// Carbon modifier mask (optionKey, controlKey, …).
    var modifiers: UInt32
    /// What the key is called, e.g. "W" or "Space".
    var key: String = ""

    static func == (a: HotKeyCombo, b: HotKeyCombo) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }

    /// "⌃⌥W"
    var title: String {
        let marks = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        let held = marks.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined()
        let preset = Self.presets.first { $0.combo == self }?.combo.key
        return held + (preset ?? (key.isEmpty ? "key \(keyCode)" : key))
    }

    static let presets: [(title: String, combo: HotKeyCombo)] = [
        ("⌃⌥W", HotKeyCombo(keyCode: UInt32(kVK_ANSI_W), modifiers: UInt32(controlKey | optionKey), key: "W")),
        ("⌥Space", HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), key: "Space")),
        ("⌃⌥Space", HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey), key: "Space")),
        ("⌥⇧Space", HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey), key: "Space")),
    ]
}

enum Settings {
    private static let defaults = UserDefaults.standard

    static let formerID = "local.elegante"

    /// Run once at launch. Brings over the settings from the app's earlier ID
    /// (leaving them there too), and says whether this is a first run: nothing
    /// set before, and nothing ever applied.
    static func prepare() -> Bool {
        if defaults.bool(forKey: "prepared") { return !defaults.bool(forKey: "welcomed") }
        let former = defaults.persistentDomain(forName: formerID) ?? [:]
        for (key, value) in former where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
        let used = !former.isEmpty || defaults.object(forKey: "style") != nil
            || defaults.object(forKey: "folder") != nil || defaults.object(forKey: "hotKeyCode") != nil
            // Someone who never changed a setting may still have applied a theme.
            || ThemedWallpapers.hasSavedCopies
        defaults.set(true, forKey: "prepared")
        if used {
            welcomed = true
        } else {
            // Nothing of the user's is rewritten until they ask for it.
            tintsIcons = false
            themesKitty = false
        }
        return !used
    }

    /// Hidden, the app is reached by its shortcut, or by opening it again.
    static var showsMenuBarIcon: Bool {
        get { !defaults.bool(forKey: "hidesMenuBarIcon") }
        set { defaults.set(!newValue, forKey: "hidesMenuBarIcon") }
    }

    /// Set once the welcome has been finished or closed.
    static var welcomed: Bool {
        get { defaults.bool(forKey: "welcomed") }
        set { defaults.set(newValue, forKey: "welcomed") }
    }

    /// `ELEGANTE_FOLDER` overrides the saved folder without touching preferences.
    static var folder: URL {
        get {
            if let path = ProcessInfo.processInfo.environment["ELEGANTE_FOLDER"] ?? defaults.string(forKey: "folder") {
                return URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            }
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Pictures/Wallpapers", isDirectory: true)
        }
        set { defaults.set(newValue.path, forKey: "folder") }
    }

    static var style: PickerStyle {
        get { defaults.string(forKey: "style").flatMap(PickerStyle.init) ?? .fan }
        set { defaults.set(newValue.rawValue, forKey: "style") }
    }

    /// The fan's hub as fractions of the screen, from the bottom left.
    static var fanHub: CGPoint {
        get {
            guard let xy = defaults.array(forKey: "fanHub") as? [Double], xy.count == 2 else {
                return CGPoint(x: 1, y: 0.5)
            }
            return CGPoint(x: xy[0], y: xy[1])
        }
        set { defaults.set([Double(newValue.x), Double(newValue.y)], forKey: "fanHub") }
    }

    /// Starred wallpapers, by path. Kept here so the image files are never touched.
    static var favorites: Set<String> {
        get { Set(defaults.stringArray(forKey: "favorites") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "favorites") }
    }

    static var sortOrder: LibrarySort {
        get { defaults.string(forKey: "sortOrder").flatMap(LibrarySort.init) ?? .name }
        set { defaults.set(newValue.rawValue, forKey: "sortOrder") }
    }

    static var transition: TransitionStyle {
        get { defaults.string(forKey: "transition").flatMap(TransitionStyle.init) ?? .open }
        set { defaults.set(newValue.rawValue, forKey: "transition") }
    }

    /// Whether the desktop blurs behind the card layouts.
    static var blursBackdrop: Bool {
        get { defaults.object(forKey: "blursBackdrop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "blursBackdrop") }
    }

    /// Whether a new wallpaper also sets the icon and widget tint.
    static var tintsIcons: Bool {
        get { defaults.object(forKey: "tintsIcons") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "tintsIcons") }
    }

    /// The terminal whose colors follow the wallpaper, if any.
    static var terminal: Terminal? {
        get {
            if let name = defaults.string(forKey: "terminal") { return Terminal(rawValue: name) }
            // From when kitty was the only one.
            return themesKitty ? .kitty : nil
        }
        set { defaults.set(newValue?.rawValue ?? "none", forKey: "terminal") }
    }

    /// Read only for installs from before `terminal`.
    static var themesKitty: Bool {
        get { defaults.object(forKey: "themesKitty") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "themesKitty") }
    }

    static var hotKey: HotKeyCombo {
        get {
            guard defaults.object(forKey: "hotKeyCode") != nil else { return HotKeyCombo.presets[0].combo }
            var combo = HotKeyCombo(keyCode: UInt32(defaults.integer(forKey: "hotKeyCode")),
                               modifiers: UInt32(defaults.integer(forKey: "hotKeyModifiers")),
                               key: defaults.string(forKey: "hotKeyName") ?? "")
            // Shortcuts saved before names were kept.
            if combo.key.isEmpty { combo.key = HotKeyCombo.presets.first { $0.combo == combo }?.combo.key ?? "" }
            return combo
        }
        set {
            defaults.set(Int(newValue.keyCode), forKey: "hotKeyCode")
            defaults.set(Int(newValue.modifiers), forKey: "hotKeyModifiers")
            defaults.set(newValue.key, forKey: "hotKeyName")
        }
    }
}
