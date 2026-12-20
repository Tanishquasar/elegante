import AppKit

/// Everything that can be set, in one place. Built again each time it opens.
final class SettingsWindow: NSObject, NSWindowDelegate {
    private static let width: CGFloat = 520
    private let rowWidth = SettingsWindow.width - 88
    let window = AppWindow(size: CGSize(width: SettingsWindow.width, height: 640), title: "Élégante Settings")
    private unowned let app: AppActions
    var onClose: () -> Void = {}

    init(app: AppActions) {
        self.app = app
        super.init()
        window.delegate = self
        build()
    }

    func windowWillClose(_ notification: Notification) {
        app.setHotKey(active: true)
        onClose()
    }

    private func build() {
        let recorder = HotKeyRecorder()
        recorder.onRecording = { [weak self] in self?.app.setHotKey(active: !$0) }
        recorder.onChange = { [weak self] combo in
            Settings.hotKey = combo
            DispatchQueue.main.async { self?.build() }
        }
        let count = app.pictures.count
        let styles = PickerStyle.allCases, effects = TransitionStyle.allCases
        var looks: [NSView] = [
            row("Layout", nil, Controls.popup(styles.map(\.title), selected: styles.firstIndex(of: Settings.style) ?? 0) {
                Settings.style = styles[$0]
            }),
            row("Apply effect", "For the card layouts", Controls.popup(
                effects.map(\.title), selected: effects.firstIndex(of: Settings.transition) ?? 0) {
                Settings.transition = effects[$0]
            }),
            row("Blur behind cards", nil, Controls.toggle(Settings.blursBackdrop) { Settings.blursBackdrop = $0 }),
        ]
        if IconTint.isInUse {
            looks.append(row("Tint icons to match", nil, Controls.toggle(Settings.tintsIcons) { on in
                Settings.tintsIcons = on
                if on, let url = NSScreen.main.flatMap({ NSWorkspace.shared.desktopImageURL(for: $0) }) { IconTint.match(url) }
            }))
        }
        looks.append(Controls.terminalRow(width: rowWidth) { [weak self] in
            DispatchQueue.main.async { self?.build() }
        })
        let bytes = ThemedWallpapers.spareBytes
        let delete = Controls.button("Delete…") { [weak self] in self?.confirmClear() }
        delete.isEnabled = bytes > 0
        let spare = bytes == 0 ? "Nothing to delete"
            : "\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) not on a display right now"
        let shortcut = row("Shortcut", app.hotKeyRegistered ? "Click to change" : "macOS wouldn't register this one", recorder)
        if let words = (shortcut as? NSStackView)?.arrangedSubviews.first as? NSStackView,
           let detail = words.arrangedSubviews.last as? NSTextField {
            recorder.explain(on: detail)
        }
        let iconHint = "When hidden, open Élégante again to get here"
        let general: [NSView] = [
            row("Wallpaper folder", "\((Settings.folder.path as NSString).abbreviatingWithTildeInPath) · \(count) pictures",
                Controls.button("Choose…") { [weak self] in self?.chooseFolder() }),
            shortcut,
            row("Show menu bar icon", iconHint, Controls.toggle(Settings.showsMenuBarIcon) { [weak self] on in
                Settings.showsMenuBarIcon = on
                self?.app.updateMenuBarIcon()
            }),
            row("Open at login", nil, Controls.toggle(Installer.opensAtLogin) { [weak self] on in
                if !Installer.setOpensAtLogin(on) { NSSound.beep(); self?.build() }
            }),
        ]
        let upkeep: [NSView] = [
            row("Saved recolored copies", spare, delete),
            row("Welcome guide", nil, Controls.button("Show Again") { [weak self] in
                self?.window.close()
                self?.app.showWelcome()
            }),
            // Quit is here too, for when there's no menu bar icon to hold it.
            row("Élégante \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")", nil,
                NSStackView(views: [
                    Controls.button("About") {
                        NSApp.activate(ignoringOtherApps: true)
                        NSApp.orderFrontStandardAboutPanel(nil)
                    },
                    Controls.button("Quit") { NSApp.terminate(nil) },
                ])),
        ]

        var sections: [NSView] = []
        for (title, rows) in [("General", general), ("Appearance", looks), ("Housekeeping", upkeep)] {
            let pane = GlassPane(radius: 18)
            let stack = Controls.stack(rows, spacing: 14)
            stack.translatesAutoresizingMaskIntoConstraints = false
            pane.content.addSubview(stack)
            let height = stack.fittingSize.height + 28
            stack.leadingAnchor.constraint(equalTo: pane.content.leadingAnchor, constant: 20).isActive = true
            stack.centerYAnchor.constraint(equalTo: pane.content.centerYAnchor).isActive = true
            pane.translatesAutoresizingMaskIntoConstraints = false
            pane.widthAnchor.constraint(equalToConstant: Self.width - 48).isActive = true
            pane.heightAnchor.constraint(equalToConstant: height).isActive = true
            // Glass is sized by its frame, which Auto Layout sets.
            pane.setFrameSize(CGSize(width: Self.width - 48, height: height))
            sections += [Controls.label(title, size: 12, weight: .semibold, secondary: true), pane]
        }
        let column = Controls.stack(sections, spacing: 8)
        column.translatesAutoresizingMaskIntoConstraints = false
        let height = column.fittingSize.height + 64

        let background = NSVisualEffectView()
        background.material = .underWindowBackground
        background.blendingMode = .behindWindow
        background.state = .active
        background.addSubview(column)
        column.topAnchor.constraint(equalTo: background.topAnchor, constant: 40).isActive = true
        column.centerXAnchor.constraint(equalTo: background.centerXAnchor).isActive = true
        let top = window.frame.maxY
        window.contentView = background
        window.setContentSize(CGSize(width: Self.width, height: height))
        window.setFrameTopLeftPoint(CGPoint(x: window.frame.minX, y: top))
    }

    private func row(_ title: String, _ detail: String?, _ control: NSView) -> NSView {
        Controls.row(title, detail, control, width: rowWidth)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = Settings.folder
        panel.prompt = "Use Folder"
        panel.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .OK, let url = panel.url else { return }
            _ = self?.app.use(folder: url)
            self?.build()
        }
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = "Delete saved recolored copies?"
        alert.informativeText = "Copies on your current desktops are kept. Another Space that still shows an older one will go back to the default picture. Your own files and your remembered edits are not touched."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn else { return }
            ThemedWallpapers.clearSpare()
            self?.build()
        }
    }
}
