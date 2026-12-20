import AppKit

/// Text and symbols for the controls.
enum UI {
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    static func width(_ text: String, _ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font(size, weight)]).width)
    }

    static func text(_ string: String, size: CGFloat, weight: NSFont.Weight = .semibold, color: CGColor,
                     frame: CGRect, scale: CGFloat, alignment: CATextLayerAlignmentMode = .center) -> CATextLayer {
        let layer = CATextLayer()
        layer.font = font(size, weight)
        layer.fontSize = size
        layer.foregroundColor = color
        layer.string = string
        layer.alignmentMode = alignment
        layer.truncationMode = .middle
        layer.frame = frame
        layer.contentsScale = scale
        return layer
    }

    /// An SF Symbol in one color, centered on a point.
    static func symbol(_ name: String, size: CGFloat, color: CGColor, center: CGPoint, scale: CGFloat) -> CALayer {
        let layer = CALayer()
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [NSColor(cgColor: color) ?? .white]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) else { return layer }
        layer.contents = image.layerContents(forContentsScale: scale)
        layer.contentsScale = scale
        layer.frame = CGRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2,
                             width: image.size.width, height: image.size.height)
        return layer
    }

    /// The round badge naming a key.
    static func key(_ letter: String, center: CGPoint, palette: UIPalette, scale: CGFloat) -> CALayer {
        let cap = CALayer()
        let width = max(18, UI.width(letter, 10, .bold) + 10)
        cap.frame = CGRect(x: center.x - width / 2, y: center.y - 9, width: width, height: 18)
        cap.cornerRadius = 9
        cap.backgroundColor = palette.ink(0.13)
        cap.addSublayer(text(letter, size: 10, weight: .bold, color: palette.inkColor,
                             frame: CGRect(x: 0, y: 2, width: width, height: 13), scale: scale))
        return cap
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
