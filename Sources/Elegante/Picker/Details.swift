import AppKit
import ImageIO

enum CardAction { case apply, favorite, reveal }

/// What can be said about a wallpaper's file.
struct CardDetails: Equatable {
    var name: String
    var facts: String

    init(_ url: URL) {
        name = url.deletingPathExtension().lastPathComponent
        var parts: [String] = []
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int,
           let height = properties[kCGImagePropertyPixelHeight] as? Int {
            parts.append("\(width) × \(height)")
        }
        parts.append(url.pathExtension.uppercased())
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let size = attributes?[.size] as? Int {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        if let date = attributes?[.modificationDate] as? Date {
            parts.append(date.formatted(date: .abbreviated, time: .omitted))
        }
        facts = parts.joined(separator: "  ·  ")
    }
}

/// The focused wallpaper's details, on glass that rises from the bottom edge.
final class DetailsPanel {
    let view = ChromeView()
    private let glass = GlassGroup(spacing: 4)
    private let card = GlassPane(radius: 26)
    private let actions = (0..<3).map { _ in GlassPane(radius: 20) }
    private var buttons: [(CGRect, CardAction)] = []
    private var panel = CGRect.zero
    private var drawn = ""

    init() {
        view.addSubview(glass)
        glass.add(card)
        actions.forEach(glass.add)
        view.isHidden = true
    }

    func hide() { view.isHidden = true }

    func show(_ details: CardDetails, favorite: Bool, palette: UIPalette, in bounds: CGSize, amount: CGFloat, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if glass.frame.size != bounds {
            view.frame = CGRect(origin: .zero, size: bounds)
            glass.frame = view.frame
        }
        view.match(palette)
        view.alphaValue = min(1, amount * 2)
        view.isHidden = amount < 0.005
        let width: CGFloat = 460, height: CGFloat = 92
        let rise = (1 - amount) * -190
        panel = CGRect(x: (bounds.width - width) / 2, y: 90 + rise, width: width, height: height)
        card.frame = panel
        let titles = [("Apply", "⏎", CardAction.apply), (favorite ? "Starred" : "Star", "F", .favorite),
                      ("Show in Finder", "", .reveal)]
        let widths: [CGFloat] = [118, 110, 148]
        var x = (bounds.width - widths.reduce(16, +)) / 2
        buttons = []
        for (i, w) in widths.enumerated() {
            // They fall further behind, so the glass stretches as it comes up.
            let rect = CGRect(x: x, y: 38 + rise * 1.25, width: w, height: 40)
            actions[i].frame = rect
            buttons.append((rect, titles[i].2))
            x += w + 8
        }

        let key = "\(details) \(favorite) \(palette)"
        guard key != drawn else { return }
        drawn = key
        for pane in actions + [card] {
            pane.tint = palette.fillColor
            pane.canvas.sublayers?.forEach { $0.removeFromSuperlayer() }
        }
        // The one that matters most takes the accent.
        let primary = CALayer()
        primary.frame = CGRect(x: 0, y: 0, width: widths[0], height: 40)
        primary.cornerRadius = 20
        primary.backgroundColor = palette.accentColor
        actions[0].canvas.addSublayer(primary)
        card.canvas.addSublayer(UI.text(details.name, size: 17, color: palette.inkColor,
                                        frame: CGRect(x: 24, y: height - 42, width: width - 48, height: 23), scale: scale))
        card.canvas.addSublayer(UI.text(details.facts, size: 11, weight: .medium, color: palette.ink(0.75),
                                        frame: CGRect(x: 12, y: 22, width: width - 24, height: 15), scale: scale))
        for (i, (title, key, _)) in titles.enumerated() {
            let w = widths[i], ink = i == 0 ? CGColor(gray: 1, alpha: 1) : palette.inkColor
            actions[i].canvas.addSublayer(UI.text(title, size: 12, color: ink,
                                                  frame: CGRect(x: 6, y: 12, width: w - (key.isEmpty ? 12 : 36), height: 16), scale: scale))
            if !key.isEmpty {
                actions[i].canvas.addSublayer(UI.key(key, center: CGPoint(x: w - 20, y: 20), palette: palette, scale: scale))
            }
        }
    }

    func hit(_ point: CGPoint) -> (inside: Bool, action: CardAction?) {
        if let button = buttons.first(where: { $0.0.contains(point) }) { return (true, button.1) }
        return (panel.contains(point), nil)
    }
}
