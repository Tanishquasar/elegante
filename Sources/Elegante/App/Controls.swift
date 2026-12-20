import AppKit
import Carbon.HIToolbox

/// The pieces the welcome and settings windows are made of: standard controls
/// on glass, so they look and behave as they do elsewhere on the Mac.
enum Controls {
    static func label(_ text: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
                      secondary: Bool = false) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = UI.font(size, weight)
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
        label.isSelectable = false
        return label
    }

    static func button(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> NSButton {
        let button = ActionButton(title: title, run: action)
        // Not .glass: inside a glass pane that bezel doesn't draw, and the button
        // reads as plain text. The standard one takes the system's look.
        button.bezelStyle = .rounded
        button.controlSize = .large
        if prominent {
            button.bezelColor = .controlAccentColor
            button.keyEquivalent = "\r"
        }
        return button
    }

    static func toggle(_ on: Bool, action: @escaping (Bool) -> Void) -> NSSwitch {
        let toggle = ActionSwitch()
        toggle.state = on ? .on : .off
        toggle.run = action
        toggle.target = toggle
        toggle.action = #selector(ActionSwitch.changed)
        return toggle
    }

    static func popup(_ titles: [String], selected: Int, action: @escaping (Int) -> Void) -> NSPopUpButton {
        let popup = ActionPopUp()
        popup.addItems(withTitles: titles)
        popup.selectItem(at: selected)
        popup.run = action
        popup.target = popup
        popup.action = #selector(ActionPopUp.changed)
        return popup
    }

    /// Every terminal that's supported; those not on this Mac can't be picked.
    static func terminalRow(width: CGFloat, changed: @escaping () -> Void) -> NSStackView {
        let all = Terminal.allCases, found = Set(Terminal.available)
        let current = Settings.terminal.flatMap { found.contains($0) ? $0 : nil }
        let titles = ["None"] + all.map { found.contains($0) ? $0.title : "\($0.title) (not installed)" }
        // A heading sits after kitty, so later items are one place further on.
        let heading = 2
        let menu = popup(titles, selected: 0) { picked in
            let index = picked > heading ? picked - 1 : picked
            Terminal.choose(index == 0 ? nil : all[index - 1]) {
                NSAlert(error: $0).runModal()
                changed()
            }
            changed()
        }
        menu.menu?.autoenablesItems = false
        for (i, terminal) in all.enumerated() { menu.item(at: i + 1)?.isEnabled = found.contains(terminal) }
        menu.menu?.insertItem(.sectionHeader(title: "Experimental"), at: heading)
        let chosen = current.flatMap(all.firstIndex).map { $0 + 1 } ?? 0
        menu.selectItem(at: chosen >= heading ? chosen + 1 : chosen)
        let detail = current.map { $0 == .kitty ? $0.note : "Experimental. \($0.note)" }
        return row("Match terminal colors", detail ?? "Follow the wallpaper in your terminal", menu, width: width)
    }

    static func stack(_ views: [NSView], spacing: CGFloat = 12) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    /// A label, what it means, and its control at the trailing edge.
    static func row(_ title: String, _ detail: String?, _ control: NSView, width: CGFloat) -> NSStackView {
        let words = stack([label(title, weight: .medium)]
                          + (detail.map { [label($0, size: 11, secondary: true)] } ?? []), spacing: 2)
        for case let text as NSTextField in words.arrangedSubviews {
            text.preferredMaxLayoutWidth = width - 190
        }
        control.setAccessibilityLabel(title)
        let row = NSStackView(views: [words, NSView(), control])
        row.orientation = .horizontal
        row.distribution = .fill
        row.widthAnchor.constraint(equalToConstant: width).isActive = true
        control.setContentHuggingPriority(.required, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return row
    }
}

private final class ActionButton: NSButton {
    private var run: () -> Void = {}

    convenience init(title: String, run: @escaping () -> Void) {
        self.init(title: title, target: nil, action: nil)
        self.run = run
        target = self
        action = #selector(pressed)
    }

    @objc private func pressed() { run() }
}

private final class ActionSwitch: NSSwitch {
    var run: (Bool) -> Void = { _ in }
    @objc func changed() { run(state == .on) }
}

private final class ActionPopUp: NSPopUpButton {
    var run: (Int) -> Void = { _ in }
    @objc func changed() { run(indexOfSelectedItem) }
}

/// A whole row that's a button: an icon, a name, a line under it, and a note or
/// tick at the end. Folders can be dropped on it if it asks for them.
final class Tile: NSButton {
    private var run: () -> Void = {}
    var onDrop: ((URL) -> Void)? {
        didSet { registerForDraggedTypes([.fileURL]) }
    }
    private var selected = false
    private var prominent = false
    private var hovered = false

    init(symbol: String, title: String, detail: String, note: String = "", selected: Bool = false,
         prominent: Bool = false, width: CGFloat, run: @escaping () -> Void) {
        super.init(frame: .zero)
        self.run = run
        self.selected = selected
        self.prominent = prominent
        self.title = ""
        isBordered = false
        wantsLayer = true
        target = self
        action = #selector(pressed)
        setAccessibilityLabel([title, detail, note, selected ? "selected" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
        layer!.cornerRadius = 14
        layer!.borderWidth = selected || prominent ? 1.5 : 1
        paint()

        let height: CGFloat = prominent ? 68 : 52
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: prominent ? 24 : 18, weight: .medium)
        icon.contentTintColor = .labelColor
        let name = NSTextField(labelWithString: title)
        name.font = UI.font(prominent ? 15 : 13, .semibold)
        name.lineBreakMode = .byTruncatingTail
        let under = NSTextField(labelWithString: detail)
        under.font = UI.font(11, .regular)
        under.textColor = .secondaryLabelColor
        under.lineBreakMode = .byTruncatingMiddle
        let end = NSTextField(labelWithString: selected ? "✓" : note)
        end.font = UI.font(selected ? 16 : 11, selected ? .bold : .medium)
        end.textColor = selected ? .labelColor : .secondaryLabelColor
        for view in [icon, name, under, end] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        for label in [name, under] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        end.setContentCompressionResistancePriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width), heightAnchor.constraint(equalToConstant: height),
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 30),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 58),
            name.trailingAnchor.constraint(lessThanOrEqualTo: end.leadingAnchor, constant: -8),
            name.bottomAnchor.constraint(equalTo: centerYAnchor, constant: 0),
            under.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            under.trailingAnchor.constraint(lessThanOrEqualTo: end.leadingAnchor, constant: -8),
            under.topAnchor.constraint(equalTo: centerYAnchor, constant: 2),
            end.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            end.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { nil }

    /// The labels are part of the button.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    private func paint() {
        let accent = NSColor.controlAccentColor
        let fill = prominent ? accent.withAlphaComponent(hovered ? 0.95 : 0.8)
            : selected ? accent.withAlphaComponent(0.32) : NSColor.white.withAlphaComponent(hovered ? 0.16 : 0.08)
        layer!.backgroundColor = fill.cgColor
        layer!.borderColor = (selected ? accent : NSColor.white.withAlphaComponent(0.22)).cgColor
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; paint() }
    override func mouseExited(with event: NSEvent) { hovered = false; paint() }

    @objc private func pressed() { run() }

    private func folder(_ info: NSDraggingInfo) -> URL? {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL]
        return urls?.first { $0.hasDirectoryPath }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard onDrop != nil, folder(sender) != nil else { return [] }
        hovered = true; paint()
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { hovered = false; paint() }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let url = folder(sender) else { return false }
        onDrop?(url)
        return true
    }
}

/// Shows the shortcut; click it, then type a new one. Esc, the ✕, a click
/// anywhere else or leaving the window keeps the old one.
final class HotKeyRecorder: NSButton {
    /// Recording needs the current shortcut let go of, or it never gets here.
    var onRecording: (Bool) -> Void = { _ in }
    var onChange: (HotKeyCombo) -> Void = { _ in }
    private(set) var recording = false
    /// Drawn as large keys rather than as one field.
    private let keycaps: Bool
    /// A line beside the recorder that says how to get out while recording.
    private weak var hint: NSTextField?
    private var idleHint = ""
    private var clickWatcher: Any?
    private var keyWatcher: NSObjectProtocol?

    init(keycaps: Bool = false) {
        self.keycaps = keycaps
        super.init(frame: .zero)
        isBordered = false
        target = self
        action = #selector(start)
        show()
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    /// ⌃, ⌥, W…
    private var keys: [String] {
        let title = Settings.hotKey.title
        let marks = title.prefix { "⌃⌥⇧⌘".contains($0) }
        return marks.map(String.init) + [String(title.dropFirst(marks.count))]
    }

    private func width(of key: String) -> CGFloat { max(62, UI.width(key, 22, .semibold) + 34) }

    override func draw(_ dirtyRect: NSRect) {
        func write(_ text: String, in box: CGRect, size: CGFloat, color: NSColor) {
            let string = NSAttributedString(string: text, attributes: [.font: UI.font(size, .semibold), .foregroundColor: color])
            string.draw(at: CGPoint(x: box.midX - string.size().width / 2, y: box.midY - string.size().height / 2))
        }
        if recording || !keycaps {
            let box = bounds.insetBy(dx: 1, dy: 1), radius: CGFloat = keycaps ? 14 : 8
            let path = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
            (recording ? NSColor.controlAccentColor.withAlphaComponent(0.25) : NSColor(white: 1, alpha: 0.12)).setFill()
            path.fill()
            (recording ? NSColor.controlAccentColor : NSColor(white: 1, alpha: 0.2)).setStroke()
            if recording { path.setLineDash([6, 4], count: 2, phase: 0) }
            path.stroke()
            guard recording else { return write(Settings.hotKey.title, in: box, size: 13, color: .labelColor) }
            let cross: CGFloat = keycaps ? 40 : 28
            write(keycaps ? "Type a new shortcut…" : "Press keys…",
                  in: CGRect(x: box.minX, y: box.minY, width: box.width - cross + 8, height: box.height),
                  size: keycaps ? 15 : 12, color: .labelColor)
            return write("✕", in: CGRect(x: box.maxX - cross, y: box.minY, width: cross, height: box.height),
                         size: keycaps ? 15 : 12, color: .secondaryLabelColor)
        }
        var x: CGFloat = 0
        // The view is flipped, so the lower edge of a key is at the larger y.
        for key in keys {
            let size = width(of: key)
            let base = CGRect(x: x, y: 6, width: size, height: 60), top = base.offsetBy(dx: 0, dy: -5)
            NSColor.black.withAlphaComponent(0.35).setFill()
            NSBezierPath(roundedRect: base, xRadius: 13, yRadius: 13).fill()
            let cap = NSBezierPath(roundedRect: top, xRadius: 13, yRadius: 13)
            NSColor(white: 1, alpha: 0.16).setFill()
            cap.fill()
            NSColor(white: 1, alpha: 0.4).setStroke()
            cap.stroke()
            write(key, in: top, size: 22, color: .white)
            x += size + 10
        }
    }

    override var intrinsicContentSize: NSSize {
        if keycaps { return NSSize(width: max(262, keys.reduce(0) { $0 + width(of: $1) + 10 }), height: 68) }
        return NSSize(width: max(150, UI.width(Settings.hotKey.title, 13, .semibold) + 40), height: 28)
    }

    /// Has this label say how to cancel, for as long as it's recording.
    func explain(on label: NSTextField) {
        hint = label
        idleHint = label.stringValue
    }

    func show() {
        title = ""
        hint?.stringValue = recording ? "esc or ✕ to cancel" : idleHint
        invalidateIntrinsicContentSize()
        needsDisplay = true
        setAccessibilityLabel("Shortcut: \(Settings.hotKey.title). Press to change.")
    }

    @objc private func start() {
        guard !recording else { return }
        recording = true
        window?.makeFirstResponder(self)
        onRecording(true)
        show()
        // Clicking anywhere else doesn't move the focus by itself.
        if let click = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            if let self, event.window !== self.window || !self.bounds.contains(self.convert(event.locationInWindow, from: nil)) {
                self.stop()
            }
            return event
        }) { clickWatcher = click }
        keyWatcher = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in self?.stop() }
    }

    override func mouseDown(with event: NSEvent) {
        if recording { stop() } else { super.mouseDown(with: event) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stop() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func stop() {
        guard recording else { return }
        recording = false
        clickWatcher.map(NSEvent.removeMonitor)
        keyWatcher.map(NotificationCenter.default.removeObserver)
        (clickWatcher, keyWatcher) = (nil, nil)
        onRecording(false)
        show()
    }

    override func resignFirstResponder() -> Bool {
        stop()
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        if event.keyCode == UInt16(kVK_Escape) { return stop() }
        guard let combo = Self.combo(for: event) else { return NSSound.beep() }
        onChange(combo)
        stop()
    }

    /// Nil unless ⌃, ⌥ or ⌘ is held, or it's a function key: a plain letter
    /// would be taken from every other app.
    static func combo(for event: NSEvent) -> HotKeyCombo? {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]
        let function = functionKeys.firstIndex(of: Int(event.keyCode))
        guard function != nil || modifiers & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←",
                     kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
        let typed = event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        let key = function.map { "F\($0 + 1)" } ?? named[Int(event.keyCode)] ?? typed
        guard !key.isEmpty else { return nil }
        return HotKeyCombo(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers), key: key)
    }
}
