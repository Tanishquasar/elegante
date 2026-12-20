import AppKit

/// The controls over the picker: a layout switcher, groups of tools and a line
/// of keys, each on its own pane of glass.
final class Dock {
    enum Action: Equatable {
        case layout(PickerStyle), nextLayout
        case filter(LibraryFilter)
        case star, random, sort, transition, backdrop, details
    }

    struct Content: Equatable {
        /// Nil leaves only the line of keys, as in the pinwheel.
        var style: PickerStyle?
        var filter: LibraryFilter
        /// Only the colors some wallpaper has.
        var colors: [ColorBucket]
        var starred: Bool
        var hasFavorites: Bool
        var sort: LibrarySort
        var transition: TransitionStyle
        var backdrop: Bool
        var hint: String
    }

    private struct Button {
        var rect: CGRect
        var action: Action
    }

    let view = ChromeView()
    private let glass = GlassGroup(spacing: 4)
    /// The switcher, three groups of tools and the keys, kept for good so the
    /// glass never blinks.
    private let panes = (0..<5).map { _ in GlassPane() }
    private let selection = CALayer()
    private let hover = CALayer()
    private var buttons: [Button] = []
    private var panels: [CGRect] = []
    private var segments: [PickerStyle: CGRect] = [:]
    private var built: (content: Content, palette: UIPalette, origin: CGFloat, width: CGFloat)?
    private var hovered: Int?
    // The marker's two ends move at different speeds, so it stretches like a drop.
    private var markLeft = Spring(0, omega: 20)
    private var markRight = Spring(0, omega: 20)
    private var marked: CGRect?

    init() {
        view.addSubview(glass)
        panes.forEach(glass.add)
        selection.zPosition = -1
        hover.zPosition = -2
    }

    var opacity: CGFloat {
        get { view.isHidden ? 0 : view.alphaValue }
        set {
            view.alphaValue = newValue
            view.isHidden = newValue < 0.005
        }
    }

    /// Lays a pane over `rect` and returns a layer on it that takes the same
    /// coordinates as the dock.
    private func place(_ pane: GlassPane, _ rect: CGRect, palette: UIPalette) -> CALayer {
        pane.isHidden = false
        pane.frame = rect
        pane.radius = rect.height / 2
        pane.tint = palette.fillColor
        pane.canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        let labels = CALayer()
        labels.frame = CGRect(x: -rect.minX, y: -rect.minY, width: 0, height: 0)
        pane.canvas.addSublayer(labels)
        panels.append(rect)
        return labels
    }

    private static func swatch(_ bucket: ColorBucket) -> CGColor {
        let hex: [Int] = [0xE5534B, 0xE8893A, 0xD9B72F, 0x4FA653, 0x2FA9B8, 0x4C8DE8, 0x9A6CE0, 0xDB61A2, 0x8B949E]
        let c = hex[bucket.rawValue]
        return CGColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255,
                       blue: CGFloat(c & 255) / 255, alpha: 1)
    }

    /// Everything from the top edge of the dock down.
    static func height(_ content: Content) -> CGFloat { content.style == nil ? 26 : 40 + 8 + 40 + 8 + 26 }

    func frame(_ content: Content, size: CGSize, top: CGFloat) -> CGRect {
        let width = built?.width ?? 900
        return CGRect(x: (size.width - width) / 2, y: top - Self.height(content), width: width, height: Self.height(content))
    }

    /// Draws with its top at `top`. Returns true while something is still moving.
    func update(_ content: Content, palette: UIPalette, size: CGSize, top: CGFloat, dt: Double, scale: CGFloat) -> Bool {
        if glass.frame.size != size {
            view.frame = CGRect(origin: .zero, size: size)
            glass.frame = view.frame
            built = nil
        }
        view.match(palette)
        if built?.content != content || built?.palette != palette || built?.origin != top {
            build(content, palette: palette, size: size, top: top, scale: scale)
        }
        guard let style = content.style, let segment = segments[style] else {
            selection.isHidden = true
            return false
        }
        if marked != segment {
            // The end facing the way it's going leads.
            let rightward = segment.midX > CGFloat((markLeft.value + markRight.value) / 2)
            markLeft.omega = rightward ? 14 : 22
            markRight.omega = rightward ? 22 : 14
            markLeft.target = Double(segment.minX)
            markRight.target = Double(segment.maxX)
            if marked == nil || UI.reducesMotion {
                markLeft = Spring(markLeft.target, omega: 22)
                markRight = Spring(markRight.target, omega: 22)
            }
            marked = segment
        }
        markLeft.step(dt)
        markRight.step(dt)
        let low = markLeft.value, high = max(markRight.value, markLeft.value + Double(segment.height))
        selection.isHidden = false
        selection.frame = CGRect(x: low, y: segment.minY, width: high - low, height: segment.height)
        selection.cornerRadius = segment.height / 2
        selection.backgroundColor = palette.accentColor
        return !(markLeft.isSettled && markRight.isSettled)
    }

    private func build(_ content: Content, palette: UIPalette, size: CGSize, top: CGFloat, scale: CGFloat) {
        buttons = []
        panels = []
        segments = [:]
        hovered = nil
        hover.removeFromSuperlayer()
        panes.forEach { $0.isHidden = true }
        var width: CGFloat = 0
        var y = top

        if let style = content.style {
            // The layouts, in one long drop.
            y -= 40
            let names = PickerStyle.allCases.map { ($0, UI.width($0.title, 13) + 30) }
            let next: CGFloat = 34
            let total = names.reduce(8) { $0 + $1.1 } + next
            var x = (size.width - total) / 2
            let row = CGRect(x: x, y: y, width: total, height: 40)
            var labels = place(panes[0], row, palette: palette)
            labels.addSublayer(selection)
            x += 4
            for (option, w) in names {
                let rect = CGRect(x: x, y: y + 4, width: w, height: 32)
                segments[option] = rect
                let color = option == style ? CGColor(gray: 1, alpha: 1) : palette.inkColor
                labels.addSublayer(UI.text(option.title, size: 13, color: color,
                                           frame: CGRect(x: x, y: y + 12, width: w, height: 17), scale: scale))
                buttons.append(Button(rect: rect, action: .layout(option)))
                x += w
            }
            let cap = CGRect(x: x + 4, y: y + 4, width: next, height: 32)
            labels.addSublayer(UI.key("/", center: CGPoint(x: cap.midX, y: cap.midY), palette: palette, scale: scale))
            buttons.append(Button(rect: cap, action: .nextLayout))
            width = total

            // The tools: each its own drop, those of a group touching.
            y -= 48
            var groups: [[(width: CGFloat, action: Action, draw: (CGRect) -> Void)]] = []
            // Each group draws on its own pane.
            func tool(_ label: String, _ key: String, symbol: String, _ action: Action, on: Bool = false)
                -> (CGFloat, Action, (CGRect) -> Void) {
                let w = UI.width(label, 12) + 68
                return (w, action, { rect in
                    if on {
                        let mark = CALayer()
                        mark.frame = rect.insetBy(dx: 3, dy: 3)
                        mark.cornerRadius = mark.frame.height / 2
                        mark.backgroundColor = palette.ink(0.12)
                        labels.addSublayer(mark)
                    }
                    labels.addSublayer(UI.symbol(symbol, size: 12, color: palette.inkColor,
                                                 center: CGPoint(x: rect.minX + 20, y: rect.midY), scale: scale))
                    labels.addSublayer(UI.text(label, size: 12, color: palette.inkColor,
                                               frame: CGRect(x: rect.minX + 33, y: rect.midY - 8, width: w - 66, height: 16),
                                               scale: scale))
                    labels.addSublayer(UI.key(key, center: CGPoint(x: rect.maxX - 19, y: rect.midY),
                                              palette: palette, scale: scale))
                })
            }
            var colors: [(width: CGFloat, action: Action, draw: (CGRect) -> Void)] = []
            colors.append((62, .filter(.all), { rect in
                labels.addSublayer(UI.text("All", size: 12, color: palette.inkColor,
                                           frame: CGRect(x: rect.minX + 9, y: rect.midY - 8, width: 22, height: 16), scale: scale))
                labels.addSublayer(UI.key("0", center: CGPoint(x: rect.maxX - 19, y: rect.midY), palette: palette, scale: scale))
            }))
            for (i, bucket) in content.colors.enumerated() {
                let chosen = content.filter == .color(bucket)
                colors.append((34, .filter(chosen ? .all : .color(bucket)), { rect in
                    let dot = CALayer()
                    dot.frame = CGRect(x: rect.midX - 11, y: rect.midY - 11, width: 22, height: 22)
                    dot.cornerRadius = 11
                    dot.backgroundColor = Self.swatch(bucket)
                    dot.borderWidth = chosen ? 2.5 : 0
                    dot.borderColor = palette.inkColor
                    labels.addSublayer(dot)
                    let number = UI.text("\(i + 1)", size: 10, weight: .heavy, color: CGColor(gray: 1, alpha: 1),
                                         frame: CGRect(x: rect.minX, y: rect.midY - 7, width: rect.width, height: 13), scale: scale)
                    number.shadowOpacity = 0.6
                    number.shadowRadius = 1.5
                    number.shadowOffset = .zero
                    labels.addSublayer(number)
                }))
            }
            groups.append(colors)
            var picks = [tool(content.starred ? "Starred" : "Star", "F",
                              symbol: content.starred ? "star.fill" : "star", .star, on: content.starred)]
            if content.hasFavorites || content.filter == .favorites {
                picks.append(tool("Only stars", "G", symbol: "line.3.horizontal.decrease",
                                  .filter(content.filter == .favorites ? .all : .favorites), on: content.filter == .favorites))
            }
            picks.append(tool("Random", "R", symbol: "dice", .random))
            groups.append(picks.map { (width: $0.0, action: $0.1, draw: $0.2) })
            var view = [tool("Sort: \(content.sort.rawValue.capitalized)", "O", symbol: "arrow.up.arrow.down", .sort)]
            // The fan has its own way out, and covers the screen.
            if style != .fan {
                view.append(tool("Effect: \(content.transition.title)", "T", symbol: "sparkles", .transition))
                view.append(tool("Blur", "B", symbol: "drop.halffull", .backdrop, on: content.backdrop))
            }
            view.append(tool("Info", "I", symbol: "info", .details))
            groups.append(view.map { (width: $0.0, action: $0.1, draw: $0.2) })

            let inner: CGFloat = 2, outer: CGFloat = 12
            let span = groups.reduce(0) { sum, group in
                sum + group.reduce(0) { $0 + $1.width } + inner * CGFloat(group.count - 1)
            } + outer * CGFloat(groups.count - 1)
            width = max(width, span)
            var tx = (size.width - span) / 2
            for (index, group) in groups.enumerated() {
                let wide = group.reduce(0) { $0 + $1.width } + inner * CGFloat(group.count - 1)
                labels = place(panes[index + 1], CGRect(x: tx, y: y, width: wide, height: 40), palette: palette)
                for item in group {
                    let rect = CGRect(x: tx, y: y, width: item.width, height: 40)
                    item.draw(rect)
                    buttons.append(Button(rect: rect, action: item.action))
                    tx += item.width + inner
                }
                tx += outer - inner
            }
            y -= 8
        }

        let noteWidth = UI.width(content.hint, 11, .medium) + 30
        y -= 26
        let note = CGRect(x: (size.width - noteWidth) / 2, y: y, width: noteWidth, height: 26)
        place(panes[4], note, palette: palette).addSublayer(UI.text(content.hint, size: 11, weight: .medium, color: palette.ink(0.8),
                                   frame: CGRect(x: note.minX, y: note.minY + 6, width: noteWidth, height: 15), scale: scale))
        built = (content, palette, top, max(width, noteWidth))
    }

    /// Whether a point is on the dock, and what clicking it would do.
    func hit(_ point: CGPoint) -> (inside: Bool, action: Action?) {
        guard opacity > 0.5 else { return (false, nil) }
        if let button = buttons.first(where: { $0.rect.contains(point) }) { return (true, button.action) }
        // The gaps between drops count too: a click there mustn't apply.
        return (panels.contains { $0.insetBy(dx: -8, dy: -8).contains(point) }, nil)
    }

    /// Lights the button under the pointer.
    func hover(_ point: CGPoint) {
        let now = opacity > 0.5 ? buttons.firstIndex { $0.rect.contains(point) } : nil
        guard now != hovered else { return }
        hovered = now
        hover.removeFromSuperlayer()
        guard let now, let built, let pane = panes.first(where: { !$0.isHidden && $0.frame.intersects(buttons[now].rect) }),
              let labels = pane.canvas.sublayers?.first else { return }
        let rect = buttons[now].rect.insetBy(dx: 3, dy: buttons[now].rect.height > 34 ? 3 : 0)
        hover.frame = rect
        hover.cornerRadius = rect.height / 2
        hover.backgroundColor = built.palette.ink(0.12)
        labels.addSublayer(hover)
    }
}
