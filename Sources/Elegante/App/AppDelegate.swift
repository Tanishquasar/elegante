import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, AppActions {
    private let store = WallpaperStore()
    private let cache = ThumbnailCache()
    private lazy var picker = PickerController(store: store, cache: cache)
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private var welcome: Welcome?
    private var settings: SettingsWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let firstRun = Settings.prepare()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "photo.on.rectangle.angled",
                                           accessibilityDescription: "Élégante")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateMenuBarIcon()

        registerHotKey()
        rescan()
        picker.onEmptyLibrary = { [weak self] in self?.showWelcome(at: .folder) }
        if firstRun || ProcessInfo.processInfo.environment["ELEGANTE_WELCOME"] != nil { showWelcome() }

        // Debug: open the picker straight away (ELEGANTE_OPEN=fan|strip).
        if let style = ProcessInfo.processInfo.environment["ELEGANTE_OPEN"].flatMap(PickerStyle.init) {
            Settings.style = style
            picker.open()
        }
    }

    private func registerHotKey() {
        hotKey = nil // unregister the old combo first
        hotKey = HotKey(Settings.hotKey) { [weak self] in
            self?.welcome?.hotKeyPressed()
            self?.picker.toggle()
        }
    }

    // MARK: - Windows

    func updateMenuBarIcon() { statusItem.isVisible = Settings.showsMenuBarIcon }

    var pictures: [URL] { store.urls }
    var hotKeyRegistered: Bool { hotKey != nil }

    func setHotKey(active: Bool) {
        if active { registerHotKey() } else { hotKey = nil }
    }

    func use(folder: URL) -> [URL] {
        Settings.folder = folder
        rescan()
        return store.urls
    }

    func showWelcome() { showWelcome(at: .hello) }

    private func showWelcome(at step: Welcome.Step) {
        if welcome == nil {
            welcome = Welcome(app: self, start: step)
            welcome?.onClose = { [weak self] in self?.welcome = nil }
        }
        welcome?.window.present()
    }

    @objc private func showSettings() {
        if settings == nil {
            settings = SettingsWindow(app: self)
            settings?.onClose = { [weak self] in self?.settings = nil }
        }
        settings?.window.present()
    }

    @objc private func showWelcomeFromMenu() { showWelcome() }

    /// Opening the app again is the way in when its menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let welcome { welcome.window.present() } else { showSettings() }
        return false
    }

    @objc private func rescan() {
        store.scan(Settings.folder)
        cache.prewarm(store.urls)
        ColorIndex.shared.scan(store.urls)
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        store.scan(Settings.folder)

        if store.urls.isEmpty {
            menu.addItem(item("No wallpapers: choose a folder…", #selector(chooseFolder)))
        } else {
            let open = item("Open Picker", #selector(openPicker))
            let typed = Settings.hotKey.keyCode == UInt32(kVK_Space) ? " " : Settings.hotKey.key.lowercased()
            if let key = typed.count == 1 ? typed : nil {
                open.keyEquivalent = key
                open.keyEquivalentModifierMask = cocoaModifiers(Settings.hotKey.modifiers)
            }
            menu.addItem(open)

            let current = NSScreen.main.flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
                .flatMap { store.index(of: ThemedWallpapers.origin(of: $0).url) }
            let list = NSMenu()
            for (index, url) in store.urls.enumerated() {
                let entry = item(url.deletingPathExtension().lastPathComponent, #selector(applyFromMenu))
                entry.representedObject = url
                entry.state = index == current ? .on : .off
                list.addItem(entry)
            }
            menu.addItem(submenu("Set Wallpaper", list))
            menu.addItem(item("Random Wallpaper", #selector(applyRandom)))
        }

        let styles = NSMenu()
        for style in PickerStyle.allCases {
            let entry = item(style.title, #selector(chooseStyle))
            entry.representedObject = style.rawValue
            entry.state = style == Settings.style ? .on : .off
            styles.addItem(entry)
        }
        menu.addItem(submenu("Layout", styles))

        let transitions = NSMenu()
        for style in TransitionStyle.allCases {
            let entry = item(style.title, #selector(chooseTransition))
            entry.representedObject = style.rawValue
            entry.state = style == Settings.transition ? .on : .off
            transitions.addItem(entry)
        }
        menu.addItem(submenu("Apply Transition", transitions))
        let blur = item("Blur Behind Cards", #selector(toggleBackdrop))
        blur.state = Settings.blursBackdrop ? .on : .off
        menu.addItem(blur)


        menu.addItem(.separator())
        let preferences = item("Settings…", #selector(showSettings))
        preferences.keyEquivalent = ","
        menu.addItem(preferences)
        menu.addItem(item("Show Welcome…", #selector(showWelcomeFromMenu)))
        menu.addItem(item("Choose Folder…", #selector(chooseFolder)))
        menu.addItem(item("Rescan", #selector(rescan)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Élégante", action: #selector(NSApplication.terminate), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private func cocoaModifiers(_ carbon: UInt32) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if carbon & UInt32(optionKey) != 0 { flags.insert(.option) }
        if carbon & UInt32(controlKey) != 0 { flags.insert(.control) }
        if carbon & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if carbon & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    // MARK: - Actions

    @objc func openPicker() {
        // Let the menu finish closing, or it takes key status back from the panel.
        DispatchQueue.main.async { self.picker.open() }
    }

    @objc private func applyFromMenu(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        guard FileManager.default.fileExists(atPath: url.path) else {
            NSSound.beep()
            rescan()
            return
        }
        // As it was last applied, palette and all.
        let wallpaper = Edits.wallpaper(url)
        guard wallpaper.isRecolored else { return CrossfadeWindow.apply(url) }
        let size = ThemedWallpapers.displayPixels
        DispatchQueue.global(qos: .userInitiated).async {
            let file = ThemedWallpapers.create(url, theme: wallpaper.theme, look: wallpaper.look,
                                               width: size.width, height: size.height)
            DispatchQueue.main.async { if let file { CrossfadeWindow.apply(file) } else { NSSound.beep() } }
        }
    }

    @objc private func applyRandom() {
        // Once the menu has closed, as with Open Picker.
        DispatchQueue.main.async { self.picker.openRandom() }
    }

    @objc private func chooseTransition(_ sender: NSMenuItem) {
        if let style = (sender.representedObject as? String).flatMap(TransitionStyle.init) {
            Settings.transition = style
        }
    }

    @objc private func toggleBackdrop() { Settings.blursBackdrop.toggle() }

    @objc private func chooseStyle(_ sender: NSMenuItem) {
        if let style = (sender.representedObject as? String).flatMap(PickerStyle.init) {
            Settings.style = style
        }
    }

    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = Settings.folder
        panel.prompt = "Use Folder"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Settings.folder = url
        rescan()
    }
}
