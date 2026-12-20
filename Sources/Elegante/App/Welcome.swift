import AppKit

/// What the welcome and settings windows ask of the app.
protocol AppActions: AnyObject {
    /// Uses this folder from now on. Returns the pictures in it.
    func use(folder: URL) -> [URL]
    var pictures: [URL] { get }
    /// Registers the saved shortcut, or lets go of it while one is being typed.
    func setHotKey(active: Bool)
    var hotKeyRegistered: Bool { get }
    func openPicker()
    func showWelcome()
    /// Shows or hides the menu bar icon, as Settings now says.
    func updateMenuBarIcon()
}

/// A window that is all content, closing on ⌘W as usual without a menu bar.
final class AppWindow: NSWindow {
    init(size: CGSize, title: String) {
        super.init(contentRect: CGRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        self.title = title
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        center()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case "w": performClose(nil)
        case "q": NSApp.terminate(nil)
        default: return false
        }
        return true
    }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }
}

/// The first run: a folder, a shortcut tried out, and a few choices.
final class Welcome: NSObject, NSWindowDelegate {
    enum Step: Int, CaseIterable { case hello, folder, shortcut, finish }

    static let size = CGSize(width: 880, height: 580)
    let window = AppWindow(size: Welcome.size, title: "Welcome to Élégante")
    private unowned let app: AppActions
    private let fan = FanBackdrop(frame: CGRect(origin: .zero, size: Welcome.size))
    private let preview = LayoutPreview(frame: CGRect(origin: .zero, size: Welcome.size))
    private let card = GlassPane(radius: 28)
    private let hub = GlassPane(radius: 52)
    private var body = NSView()
    private(set) var step = Step.hello
    private var pictures: [URL] = []
    /// The shortcut has opened the picker at least once.
    private var tried = false
    var onClose: () -> Void = {}
    /// Keeps the fan turning behind the last page.
    private var spin: Timer?

    init(app: AppActions, start: Step = .hello) {
        self.app = app
        super.init()
        let content = NSView(frame: CGRect(origin: .zero, size: Self.size))
        content.wantsLayer = true
        window.contentView = content
        window.delegate = self
        content.addSubview(fan)
        content.addSubview(preview)
        preview.isHidden = true
        content.addSubview(card)
        content.addSubview(hub)
        card.frame = CGRect(x: 28, y: 28, width: 430, height: Self.size.height - 56)
        card.tint = CGColor(srgbRed: 0.05, green: 0.04, blue: 0.09, alpha: 0.7)
        hub.frame = CGRect(x: Self.size.width * 0.78 - 52, y: Self.size.height / 2 - 52, width: 104, height: 104)
        hub.tint = CGColor(gray: 0, alpha: 0.35)
        pictures = app.pictures
        fan.show(pictures)
        show(start)
    }

    /// The shortcut was pressed while this window is up.
    func hotKeyPressed() {
        guard step == .shortcut, !tried else { return }
        tried = true
        fan.turn(Welcome.Step.allCases.count)
        show(.shortcut)
    }

    func windowWillClose(_ notification: Notification) {
        Settings.welcomed = true
        app.setHotKey(active: true)
        preview.stop()
        spin?.invalidate()
        onClose()
    }

    func show(_ new: Step) {
        if new != step { fan.turn(new.rawValue - step.rawValue) }
        step = new
        let next: NSView
        switch new {
        case .hello: next = hello()
        case .folder: next = folder()
        case .shortcut: next = shortcut()
        case .finish: next = finish()
        }
        let old = body
        body = next
        next.translatesAutoresizingMaskIntoConstraints = false
        card.content.addSubview(next)
        NSLayoutConstraint.activate([
            next.leadingAnchor.constraint(equalTo: card.content.leadingAnchor, constant: 36),
            next.trailingAnchor.constraint(equalTo: card.content.trailingAnchor, constant: -36),
            next.topAnchor.constraint(equalTo: card.content.topAnchor, constant: 48),
            next.bottomAnchor.constraint(equalTo: card.content.bottomAnchor, constant: -28),
        ])
        old.removeFromSuperview()
        next.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = UI.reducesMotion ? 0.1 : 0.3
            next.animator().alphaValue = 1
        }
        showHub()
        showLayout()
        NSAccessibility.post(element: window, notification: .layoutChanged)
    }

    /// On the last page the backdrop is the chosen layout.
    private func showLayout() {
        let style = step == .finish && Settings.style != .fan ? Settings.style : nil
        preview.show(style, pictures: pictures)
        fan.isHidden = style != nil
        hub.isHidden = style != nil
        // The other layouts move as a preview, so the fan does too.
        spin?.invalidate()
        spin = nil
        guard step == .finish, style == nil, !UI.reducesMotion else { return }
        let timer = Timer(timeInterval: 1.8, repeats: true) { [weak self] _ in self?.fan.turn(1) }
        RunLoop.main.add(timer, forMode: .common)
        spin = timer
    }

    /// The hub counts the steps, as the fan's does its pictures.
    private func showHub() {
        hub.content.subviews.forEach { $0.removeFromSuperview() }
        let big = Controls.label(tried && step == .shortcut ? "✓" : String(format: "%02d", step.rawValue + 1),
                                 size: 34, weight: .bold)
        let small = Controls.label("of \(String(format: "%02d", Step.allCases.count))", size: 11, secondary: true)
        for (label, y) in [(big, CGFloat(38)), (small, 22)] {
            label.alignment = .center
            label.frame = CGRect(x: 0, y: y, width: 104, height: label.intrinsicContentSize.height)
            hub.content.addSubview(label)
        }
    }

    /// Title and words at the top, what to do in the middle, the way on at the bottom.
    private func page(_ title: String, _ words: String, _ middle: [NSView], back: Bool = true,
                      primary: NSButton) -> NSView {
        let heading = Controls.label(title, size: 28, weight: .bold)
        let text = Controls.label(words, size: 14, secondary: true)
        for label in [heading, text] { label.preferredMaxLayoutWidth = 358 }
        let top = Controls.stack([heading, text] + middle, spacing: 16)
        let way = NSStackView()
        way.orientation = .horizontal
        if back {
            way.addView(Controls.button("Back") { [weak self] in
                guard let self, let before = Step(rawValue: self.step.rawValue - 1) else { return }
                self.show(before)
            }, in: .leading)
        }
        way.addView(primary, in: .trailing)
        let page = NSView()
        for view in [top, way] {
            view.translatesAutoresizingMaskIntoConstraints = false
            page.addSubview(view)
            view.leadingAnchor.constraint(equalTo: page.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: page.trailingAnchor).isActive = true
        }
        top.topAnchor.constraint(equalTo: page.topAnchor).isActive = true
        way.bottomAnchor.constraint(equalTo: page.bottomAnchor).isActive = true
        return page
    }

    private func forward(_ title: String = "Continue") -> NSButton {
        Controls.button(title, prominent: true) { [weak self] in
            guard let self, let after = Step(rawValue: self.step.rawValue + 1) else { return }
            self.show(after)
        }
    }

    private func hello() -> NSView {
        var middle: [NSView] = [
            feature("square.stack.3d.up", "Six ways to browse", "Fan, strip, depth, collection, wall and cards."),
            feature("paintpalette", "Popular palettes", "Recolor a picture and fine-tune it in the studio."),
            feature("clock.arrow.circlepath", "Saved edits", "Each picture keeps its palette and adjustments."),
        ]
        if Installer.shouldMove {
            let note = Controls.label("Élégante is running from a temporary folder. Move it to Applications first.", weight: .medium)
            note.preferredMaxLayoutWidth = 358
            middle += [note, Controls.button("Move to Applications") {
                do { try Installer.move() } catch { NSAlert(error: error).runModal() }
            }]
        }
        return page("Élégante",
                    "Browse and set wallpapers from one keyboard shortcut. Setup takes about a minute.",
                    middle, back: false, primary: forward("Get Started"))
    }

    private func feature(_ symbol: String, _ title: String, _ detail: String) -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        icon.widthAnchor.constraint(equalToConstant: 30).isActive = true
        let words = Controls.stack([Controls.label(title, weight: .semibold),
                                    Controls.label(detail, size: 12, secondary: true)], spacing: 2)
        for case let label as NSTextField in words.arrangedSubviews { label.preferredMaxLayoutWidth = 316 }
        let row = NSStackView(views: [icon, words])
        row.spacing = 10
        row.alignment = .centerY
        return row
    }

    private func folder() -> NSView {
        let home = FileManager.default.homeDirectoryForCurrentUser
        // Only places macOS lets an app read without asking.
        var places: [(String, URL)] = [
            ("Pictures ▸ Wallpapers", home.appendingPathComponent("Pictures/Wallpapers")),
            ("Pictures", home.appendingPathComponent("Pictures")),
            ("The ones macOS comes with", URL(fileURLWithPath: "/System/Library/Desktop Pictures")),
        ]
        if !places.contains(where: { $0.1.path == Settings.folder.path }) {
            places.insert((Settings.folder.lastPathComponent, Settings.folder), at: 0)
        }
        let store = WallpaperStore()
        let width: CGFloat = 358
        var rows: [NSView] = places.compactMap { name, url in
            store.scan(url)
            guard !store.urls.isEmpty else { return nil }
            return Tile(symbol: url.path.hasPrefix("/System") ? "apple.logo" : "folder.fill", title: name,
                        detail: (url.path as NSString).abbreviatingWithTildeInPath,
                        note: store.urls.count == 1 ? "1 picture" : "\(store.urls.count) pictures",
                        selected: url.path == Settings.folder.path, width: width) { [weak self] in
                self?.choose(url)
            }
        }
        let other = Tile(symbol: "folder.badge.plus", title: "Choose a Folder…", detail: "or drop one here",
                         prominent: true, width: width) { [weak self] in
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.prompt = "Use Folder"
            panel.directoryURL = Settings.folder
            if panel.runModal() == .OK, let url = panel.url { self?.choose(url) }
        }
        other.onDrop = { [weak self] url in DispatchQueue.main.async { self?.choose(url) } }
        if rows.count > 3 { rows = Array(rows.prefix(3)) }
        let found = Controls.label(rows.isEmpty ? "No pictures found in the usual places." : "Found on this Mac",
                                   size: 11, weight: .semibold, secondary: true)
        let done = forward()
        done.isEnabled = !pictures.isEmpty
        return page("Your pictures",
                    pictures.isEmpty
                        ? "Choose a folder of JPG, PNG, HEIC or WebP pictures. Élégante never changes them."
                        : "Élégante reads your pictures and never changes them.",
                    [other, Controls.stack([found] + rows, spacing: 8)], primary: done)
    }

    private func choose(_ url: URL) {
        pictures = app.use(folder: url)
        fan.show(pictures)
        if pictures.isEmpty { NSSound.beep() }
        show(.folder)
    }

    private func shortcut() -> NSView {
        let recorder = HotKeyRecorder(keycaps: true)
        recorder.onRecording = { [weak self] in self?.app.setHotKey(active: !$0) }
        recorder.onChange = { [weak self] combo in
            Settings.hotKey = combo
            self?.tried = false
            DispatchQueue.main.async { self?.show(.shortcut) }
        }
        let change = Controls.label("Click the keys to change them.", size: 11, secondary: true)
        recorder.explain(on: change)
        let status = !app.hotKeyRegistered
            ? Tile(symbol: "exclamationmark.triangle", title: "macOS wouldn't take that one",
                   detail: "Click the keys and type another", width: 358) {}
            : tried
            ? Tile(symbol: "checkmark.circle.fill", title: "That's it", detail: "esc closes the picker and brings you back",
                   selected: true, width: 358) {}
            : Tile(symbol: "hand.tap", title: "Now press it", detail: "Nothing happens? Another app has it",
                   width: 358) { [weak self] in self?.app.openPicker() }
        let inside: [(String, String)] = [("← →", "Browse"), ("↩", "Apply"), ("R", "Random"), ("/", "Switch layout"), ("esc", "Close")]
        let sheet = NSGridView(views: inside.map { keys, what in
            [Controls.label(keys, size: 12, weight: .bold), Controls.label(what, size: 12, secondary: true)]
        })
        sheet.rowSpacing = 5
        sheet.columnSpacing = 16
        let heading = Controls.label("Inside the picker", size: 11, weight: .semibold, secondary: true)
        return page("Your shortcut", "Press it anywhere to open the picker.",
                    [Controls.stack([recorder, change], spacing: 6), status, Controls.stack([heading, sheet], spacing: 6)],
                    primary: forward(tried ? "Continue" : "Skip the test"))
    }

    private func finish() -> NSView {
        let width: CGFloat = 358
        let styles = PickerStyle.allCases
        var rows: [NSView] = [
            Controls.row("Layout", "Shown behind as you pick", Controls.popup(
                styles.map(\.title), selected: styles.firstIndex(of: Settings.style) ?? 0) { [weak self] in
                    Settings.style = styles[$0]
                    self?.showLayout()
                }, width: width),
            Controls.row("Open at login", nil, Controls.toggle(Installer.opensAtLogin) {
                Installer.setOpensAtLogin($0)
            }, width: width),
        ]
        if IconTint.isInUse {
            rows.append(Controls.row("Tint icons to match", "Your icon style is Tinted",
                                     Controls.toggle(Settings.tintsIcons) { Settings.tintsIcons = $0 }, width: width))
        }
        rows.append(Controls.terminalRow(width: width) { [weak self] in
            DispatchQueue.main.async { self?.show(.finish) }
        })
        let open = Controls.button("Open Élégante", prominent: true) { [weak self] in
            guard let self else { return }
            self.window.close()
            self.app.openPicker()
        }
        let later = Controls.label("You can change all of this later. Open Settings from the menu bar icon, or open Élégante again.",
                                   size: 11, secondary: true)
        later.preferredMaxLayoutWidth = width
        return page("Make it yours", "Élégante lives in the menu bar.", rows + [later], primary: open)
    }
}
