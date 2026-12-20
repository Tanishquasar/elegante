import AppKit

/// The studio: one theme over the whole screen, a slanted before/after split and
/// a tray of adjustments. What you do on a palette is remembered for that picture.
final class Studio {
    private enum Dial: Int, CaseIterable {
        case strength, color, contrast, warmth, softness

        var title: String { ["STRENGTH", "COLOR", "CONTRAST", "WARMTH", "SOFTNESS"][rawValue] }
        var range: ClosedRange<Float> { self == .strength ? 0...1 : self == .softness ? 0.25...3 : -1...1 }
        var step: Float { self == .softness ? 0.25 : self == .strength ? 0.05 : 0.1 }
        var path: WritableKeyPath<Look, Float> {
            [\Look.strength, \Look.saturation, \Look.contrast, \Look.warmth, \Look.softness][rawValue]
        }
        /// Some only mean something with a palette.
        var needsTheme: Bool { self == .strength || self == .softness }

        func text(_ value: Float) -> String {
            switch self {
            case .strength: return "\(Int((value * 100).rounded()))"
            case .softness: return String(format: "%.3g×", value)
            default: return abs(value) < 0.005 ? "0" : String(format: "%+d", Int((value * 100).rounded()))
            }
        }
    }

    /// Horizontal run per point of height of the before/after divider.
    static let slant = 0.21
    private static let width: CGFloat = 760
    private static let height: CGFloat = 196
    private static let pairs: [String: String] = [
        "one-dark": "one-light", "rose-pine": "rose-pine-dawn", "catppuccin": "catppuccin-latte",
        "dracula": "alucard", "nord": "nord-light", "gruvbox": "gruvbox-light", "tokyo-night": "tokyo-night-day",
        "solarized": "solarized-light", "everforest": "everforest-light", "kanagawa": "kanagawa-lotus",
        "ayu": "ayu-light", "github-dark": "github-light", "nightfox": "dayfox", "duskfox": "dawnfox",
        "one-half-dark": "one-half-light", "tomorrow-night": "tomorrow", "zenbones-dark": "zenbones-light",
    ]

    private(set) var theme: Theme?
    private(set) var look: Look
    var grade: Grade { Grade(theme: theme, look: look) }

    /// 0 gone … 1 open.
    var progress = Spring(0, omega: 14)
    private var splitSpring = Spring(0.38, omega: 20)
    /// Where the split goes back to after space is let go.
    private var splitBefore: Double?
    /// Replays the swatches' entrance.
    private var pop = Spring(0, omega: 9)
    private var lift = Dial.allCases.map { _ in Spring(0, omega: 22) }
    private var selected: Dial
    private var dragging: (dial: Dial, y: CGFloat, value: Float)?
    private var draggingSplit = false
    private var scrolled = 0.0
    private var size = CGSize.zero

    var split: Double { max(0, min(1, splitSpring.value)) * max(0, min(1, progress.value)) }

    let view = ChromeView()
    private let glass = GlassGroup(spacing: 10)
    private let trayPane = GlassPane(radius: 30)
    private let tray = CALayer()
    /// Where the tray is, in view coordinates.
    private var trayFrame = CGRect.zero
    private let name = Studio.text(17, .bold)
    private let kind = Studio.text(11, .semibold)
    private let previous = CALayer()
    private let next = CALayer()
    private let hint = Studio.text(10, .medium)
    private var palette = UIPalette.neutral
    private let chips = (0..<3).map { _ in Chip() }
    private let swatchRow = CALayer()
    private var swatches: [(index: Int, layer: CALayer)] = []
    private var swatchTheme: String?
    private let dials = Dial.allCases.map { _ in DialLayer() }
    private let handle = GlassPane(radius: 20)

    /// The adjustments last made on a palette, and where to leave new ones.
    private let remembered: (Theme?) -> Look?
    private let keep: (Theme?, Look) -> Void
    /// The look the palette on show arrived with.
    private var arrived: Look

    init(theme: Theme?, look: Look, remembered: @escaping (Theme?) -> Look? = { _ in nil },
         keep: @escaping (Theme?, Look) -> Void = { _, _ in }) {
        self.theme = theme
        self.look = look
        self.remembered = remembered
        self.keep = keep
        arrived = look
        selected = theme == nil ? .color : .strength
        progress.target = 1
        pop.target = 1
        lift[selected.rawValue].target = 1

        view.addSubview(glass)
        glass.add(trayPane)
        glass.add(handle)
        tray.frame = CGRect(x: 0, y: 0, width: Self.width, height: Self.height)
        trayPane.canvas.addSublayer(tray)

        previous.frame = CGRect(x: 22, y: 160, width: 20, height: 20)
        next.frame.size = CGSize(width: 20, height: 20)
        hint.string = "←→ choose   ↑↓ adjust   [ ] palette   click a color to drop it   hold space: original   ⏎ apply   esc back"
        hint.alignmentMode = .center
        hint.frame = CGRect(x: 0, y: 10, width: Self.width, height: 14)
        for piece in [name, kind, previous, next, hint] { tray.addSublayer(piece) }
        for chip in chips { tray.addSublayer(chip) }
        swatchRow.frame = CGRect(x: 24, y: 124, width: Self.width - 48, height: 24)
        tray.addSublayer(swatchRow)
        let spacing = Self.width / CGFloat(Dial.allCases.count)
        for (i, dial) in dials.enumerated() {
            dial.position = CGPoint(x: spacing * (CGFloat(i) + 0.5), y: 82)
            dial.title.string = Dial.allCases[i].title.capitalized
            tray.addSublayer(dial)
        }

        refresh()
    }

    private func recolor(scale: CGFloat) {
        for text in [name, kind, hint] { text.foregroundColor = palette.inkColor }
        kind.foregroundColor = palette.ink(0.7)
        hint.foregroundColor = palette.ink(0.7)
        for (arrow, symbol) in [(previous, "chevron.left"), (next, "chevron.right")] {
            arrow.sublayers?.forEach { $0.removeFromSuperlayer() }
            arrow.addSublayer(UI.symbol(symbol, size: 12, color: palette.inkColor,
                                        center: CGPoint(x: 10, y: 10), scale: scale))
        }
        handle.canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        handle.canvas.addSublayer(UI.symbol("arrow.left.and.right", size: 13, color: palette.inkColor,
                                            center: CGPoint(x: 29, y: 20), scale: scale))
        trayPane.tint = palette.fillColor
        handle.tint = palette.fillColor
        for chip in chips { chip.recolor(palette) }
        for dial in dials { dial.recolor(palette) }
        refresh()
    }

    // MARK: - Keys

    /// Left and right choose a dial.
    func move(_ by: Int) {
        let usable = Dial.allCases.filter { theme != nil || !$0.needsTheme }
        let at = usable.firstIndex(of: selected) ?? 0
        select(usable[(at + by + usable.count) % usable.count])
    }

    /// Up and down turn it.
    func adjust(_ steps: Float) { set(selected, look[keyPath: selected.path] + steps * selected.step) }

    func key(_ character: Character) {
        switch character {
        case "[": cycle(-1)
        case "]": cycle(1)
        case "s": shuffle()
        case "r": reset()
        case "l": flip()
        default: break
        }
    }

    func compare(_ on: Bool) {
        if on, splitBefore == nil {
            splitBefore = splitSpring.target
            splitSpring.target = 1.05
        } else if !on, let back = splitBefore {
            splitSpring.target = back
            splitBefore = nil
        }
    }

    /// Wipes the original away, ahead of applying.
    func dismiss() {
        progress.target = 0
        splitSpring.target = 0
    }

    private var schemes: [Theme] { Theme.popular.filter { $0.isLight == (theme?.isLight ?? false) } }

    private func cycle(_ by: Int) {
        let list = schemes
        let at = theme.flatMap(list.firstIndex) ?? (by > 0 ? -1 : 0)
        show(list[(at + by + list.count) % list.count])
    }

    private func shuffle() {
        if let pick = schemes.filter({ $0 != theme }).randomElement() { show(pick) }
    }

    /// The same scheme's other lightness, where it has one.
    private func flip() {
        let light = theme?.isLight ?? false
        let paired = theme.flatMap { theme in
            light ? Self.pairs.first { $0.value == theme.id }?.key : Self.pairs[theme.id]
        }
        if let target = paired.flatMap(Theme.named) ?? Theme.popular.first(where: { $0.isLight != light }) {
            show(target)
        }
    }

    private func show(_ theme: Theme) {
        if look != arrived { keep(self.theme, look) }
        self.theme = theme
        // Its own adjustments if it has been worked on, else the dials stay as they are.
        if let own = remembered(theme) {
            look = own
        } else {
            look.off = [] // the entries belong to the old palette
        }
        arrived = look
        pop = Spring(0, omega: 9)
        pop.target = 1
        refresh()
    }

    private func reset() {
        look = .neutral
        refresh()
    }

    private func select(_ dial: Dial) {
        selected = dial
        for i in lift.indices { lift[i].target = i == dial.rawValue ? 1 : 0 }
        refresh()
    }

    private func set(_ dial: Dial, _ value: Float) {
        guard theme != nil || !dial.needsTheme else { return }
        let snapped = (value / dial.step).rounded() * dial.step
        look[keyPath: dial.path] = min(max(snapped, dial.range.lowerBound), dial.range.upperBound)
        refresh()
    }

    // MARK: - Pointer, in view coordinates

    private func inTray(_ point: CGPoint) -> CGPoint? {
        let local = CGPoint(x: point.x - trayFrame.minX, y: point.y - trayFrame.minY)
        return tray.bounds.contains(local) ? local : nil
    }

    private func dial(at local: CGPoint) -> Dial? {
        dials.firstIndex { $0.frame.insetBy(dx: -18, dy: -22).contains(local) }.flatMap(Dial.init)
    }

    func pointerDown(_ point: CGPoint) {
        guard let local = inTray(point) else {
            draggingSplit = true
            pointerDragged(point)
            return
        }
        if let dial = dial(at: local) {
            select(dial)
            dragging = (dial, point.y, look[keyPath: dial.path])
        } else if previous.frame.insetBy(dx: -10, dy: -8).contains(local) {
            cycle(-1)
        } else if next.frame.insetBy(dx: -10, dy: -8).contains(local) {
            cycle(1)
        } else if let chip = chips.firstIndex(where: { $0.frame.contains(local) }) {
            [shuffle, flip, reset][chip]()
        } else if swatchRow.frame.insetBy(dx: 0, dy: -4).contains(local) {
            let x = local.x - swatchRow.frame.minX
            guard let swatch = swatches.first(where: { x >= $0.layer.frame.minX && x < $0.layer.frame.maxX })
            else { return }
            if look.off.remove(swatch.index) == nil, look.off.count < swatches.count - 1 { look.off.insert(swatch.index) }
            refresh()
        }
    }

    func pointerDragged(_ point: CGPoint) {
        if draggingSplit, size.width > 0 {
            // Held directly, so no lag.
            splitSpring = Spring(Double(point.x / size.width), omega: 20)
        } else if let dragging {
            let span = dragging.dial.range.upperBound - dragging.dial.range.lowerBound
            set(dragging.dial, dragging.value + Float(point.y - dragging.y) / 160 * span)
        }
    }

    func pointerUp() {
        dragging = nil
        draggingSplit = false
    }

    /// Scrolling turns the dial under the pointer, or else the selected one.
    func scroll(_ amount: Double, at point: CGPoint) {
        if let under = inTray(point).flatMap(dial), under != selected { select(under) }
        scrolled += amount
        let steps = scrolled.rounded(.towardZero)
        scrolled -= steps
        if steps != 0 { adjust(Float(-steps)) }
    }

    // MARK: - Frames

    var isSettled: Bool {
        progress.isSettled && splitSpring.isSettled && pop.isSettled && lift.allSatisfy(\.isSettled)
    }

    func update(_ dt: Double, size: CGSize, scale: CGFloat, palette: UIPalette) {
        self.size = size
        if palette != self.palette || previous.sublayers == nil {
            self.palette = palette
            recolor(scale: scale)
        }
        progress.step(dt)
        splitSpring.step(dt)
        pop.step(dt)
        for i in lift.indices { lift[i].step(dt) }

        let open = CGFloat(max(0, min(1, progress.value)))
        if glass.frame.size != size {
            view.frame = CGRect(origin: .zero, size: size)
            glass.frame = view.frame
        }
        view.match(palette)
        view.alphaValue = open
        view.isHidden = open < 0.005
        // The tray rises from below the edge.
        trayFrame = CGRect(x: (size.width - Self.width) / 2, y: -Self.height + (Self.height + 34) * open,
                           width: Self.width, height: Self.height)
        trayPane.frame = trayFrame
        handle.frame = CGRect(x: size.width * split - 29, y: size.height / 2 - 20, width: 58, height: 40)
        for (i, dial) in dials.enumerated() {
            let grown = 1 + 0.14 * CGFloat(lift[i].value)
            dial.transform = CATransform3DMakeScale(grown, grown, 1)
        }
        for (i, swatch) in swatches.enumerated() {
            // Each arrives a little after the one before.
            let arrival = CGFloat(max(0, min(1, pop.value * 1.9 - Double(i) / Double(swatches.count) * 0.9)))
            let off = look.off.contains(swatch.index)
            swatch.layer.transform = CATransform3DMakeScale(1, arrival * (off ? 0.4 : 1), 1)
            swatch.layer.opacity = Float(arrival) * (off ? 0.3 : 1)
        }
        setScale(tray, scale)
    }

    private func setScale(_ layer: CALayer, _ scale: CGFloat) {
        layer.contentsScale = scale
        layer.sublayers?.forEach { setScale($0, scale) }
    }

    private func refresh() {
        let title = theme?.name ?? "Original"
        name.string = title
        let nameWidth = ceil((title as NSString).size(withAttributes: [.font: UI.font(17, .bold)]).width)
        name.frame = CGRect(x: 48, y: 159, width: nameWidth + 6, height: 22)
        next.frame = CGRect(x: name.frame.maxX + 4, y: 160, width: 20, height: 20)
        kind.string = theme.map { $0.isLight ? "Light" : "Dark" } ?? ""
        kind.frame = CGRect(x: next.frame.maxX + 12, y: 162, width: 60, height: 13)

        let labels = ["Shuffle  S", theme?.isLight == true ? "Dark  L" : "Light  L", "Reset  R"]
        var x = Self.width - 24
        for (chip, label) in zip(chips, labels).reversed() {
            chip.show(label)
            x -= chip.bounds.width
            chip.position = CGPoint(x: x, y: 158)
            x -= 4
        }

        if swatchTheme != (theme?.id ?? "") { buildSwatches() }
        for (i, layer) in dials.enumerated() {
            let dial = Dial.allCases[i]
            let usable = theme != nil || !dial.needsTheme
            let value = look[keyPath: dial.path]
            let fraction = CGFloat((value - dial.range.lowerBound) / (dial.range.upperBound - dial.range.lowerBound))
            // Two-sided dials fill from twelve o'clock.
            let origin: CGFloat = dial.range.lowerBound < 0 ? 0.5 : 0
            layer.show(usable ? dial.text(value) : "–", from: min(origin, fraction),
                       to: usable ? max(origin, fraction) : origin, selected: dial == selected, usable: usable)
        }
    }

    /// Drops of the palette, grays first and then around the hues.
    private func buildSwatches() {
        swatchTheme = theme?.id ?? ""
        swatches.forEach { $0.layer.removeFromSuperlayer() }
        swatches = []
        guard let colors = theme?.colors, !colors.isEmpty else { return }
        func key(_ i: Int) -> (Int, Float) {
            let lab = ColorGrade.oklab(colors[i])
            return hypot(lab.y, lab.z) < 0.05 ? (0, lab.x) : (1, atan2(lab.z, lab.y))
        }
        let order = colors.indices.sorted { key($0) < key($1) }
        let step = min(28, swatchRow.bounds.width / CGFloat(order.count))
        let start = (swatchRow.bounds.width - step * CGFloat(order.count)) / 2
        for (i, index) in order.enumerated() {
            let chip = CALayer()
            chip.frame = CGRect(x: start + CGFloat(i) * step, y: 0, width: step - 2, height: 24)
            chip.cornerRadius = (step - 2) / 2
            let c = colors[index]
            chip.backgroundColor = CGColor(srgbRed: CGFloat(c >> 16 & 255) / 255, green: CGFloat(c >> 8 & 255) / 255,
                                           blue: CGFloat(c & 255) / 255, alpha: 1)
            chip.borderColor = CGColor(gray: 0.5, alpha: 0.35)
            chip.borderWidth = 0.5
            swatchRow.addSublayer(chip)
            swatches.append((index, chip))
        }
    }

    fileprivate static func text(_ size: CGFloat, _ weight: NSFont.Weight) -> CATextLayer {
        let layer = CATextLayer()
        layer.font = UI.font(size, weight)
        layer.fontSize = size
        return layer
    }
}

/// A round-ended button.
private final class Chip: CALayer {
    private let label = Studio.text(11, .semibold)

    override init() {
        super.init()
        anchorPoint = .zero
        cornerRadius = 12
        label.alignmentMode = .center
        addSublayer(label)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func recolor(_ palette: UIPalette) {
        backgroundColor = palette.ink(0.12)
        label.foregroundColor = palette.inkColor
    }

    func show(_ text: String) {
        label.string = text
        bounds = CGRect(x: 0, y: 0, width: UI.width(text, 11) + 24, height: 24)
        label.frame = CGRect(x: 0, y: 4, width: bounds.width, height: 15)
    }
}

/// A small disc with a ring gauge, like the pinwheel's hub.
private final class DialLayer: CALayer {
    let title = Studio.text(9, .bold)
    private let value = Studio.text(12, .bold)
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private var palette = UIPalette.neutral

    override init() {
        super.init()
        let d: CGFloat = 54
        bounds = CGRect(x: 0, y: 0, width: d, height: d)
        cornerRadius = d / 2

        // Three quarters of a turn, clockwise from half past seven.
        let ring = CGMutablePath()
        ring.addArc(center: CGPoint(x: d / 2, y: d / 2), radius: d / 2 - 3,
                    startAngle: .pi * 1.25, endAngle: -.pi * 0.25, clockwise: true)
        for shape in [track, arc] {
            shape.path = ring
            shape.fillColor = nil
            shape.lineWidth = 4
            shape.lineCap = .round
            addSublayer(shape)
        }

        value.alignmentMode = .center
        value.frame = CGRect(x: 0, y: d / 2 - 8, width: d, height: 15)
        title.alignmentMode = .center
        title.frame = CGRect(x: -30, y: -19, width: d + 60, height: 12)
        addSublayer(value)
        addSublayer(title)
    }

    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { nil }

    func recolor(_ palette: UIPalette) {
        self.palette = palette
        backgroundColor = palette.ink(0.07)
        track.strokeColor = palette.ink(0.14)
        value.foregroundColor = palette.inkColor
        title.foregroundColor = palette.ink(0.7)
    }

    func show(_ text: String, from: CGFloat, to: CGFloat, selected: Bool, usable: Bool) {
        value.string = text
        arc.strokeStart = from
        arc.strokeEnd = to
        arc.strokeColor = selected ? palette.accentColor : palette.ink(0.5)
        borderWidth = selected ? 2 : 0
        borderColor = palette.accentColor
        opacity = usable ? 1 : 0.35
    }
}
