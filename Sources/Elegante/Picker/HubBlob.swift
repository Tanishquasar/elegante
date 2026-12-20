import AppKit

/// The disc on the fan's hub: the number of the focused wallpaper, and the
/// handle that moves the fan. While it's dragged a droplet of glass trails it.
final class HubBlob {
    static let diameter: CGFloat = 76

    let view = ChromeView()
    private let glass = GlassGroup(spacing: 26)
    private let disc = GlassPane()
    private let drop = GlassPane()
    private let number = CATextLayer()
    private let total = CATextLayer()
    private let star = CALayer()
    private var labelled = ""

    init() {
        view.addSubview(glass)
        glass.add(drop)
        glass.add(disc)
        for (text, size, weight) in [(number, 24.0, NSFont.Weight.bold), (total, 10.0, .semibold)] {
            text.font = UI.font(size, weight)
            text.fontSize = size
            text.alignmentMode = .center
            disc.canvas.addSublayer(text)
        }
        disc.canvas.addSublayer(star)
        view.isHidden = true // until the first frame places it
    }

    /// `tail` lags behind `center` while the hub moves; `size` 0 hides it.
    func show(center: CGPoint, tail: CGPoint, in bounds: CGSize, index: Int, count: Int, favorite: Bool,
              palette: UIPalette, size: CGFloat, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        view.alphaValue = min(1, size * 1.5)
        view.isHidden = size <= 0.02
        guard size > 0.02 else { return }
        if glass.frame.size != bounds {
            view.frame = CGRect(origin: .zero, size: bounds)
            glass.frame = view.frame
        }
        view.match(palette)
        let d = (Self.diameter * size).rounded()
        disc.frame = CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d)
        disc.radius = d / 2
        disc.tint = palette.fillColor
        let lag = hypot(tail.x - center.x, tail.y - center.y)
        drop.isHidden = lag <= 3
        if lag > 3 {
            let small = max(28, d * 0.62 - lag * 0.04)
            drop.frame = CGRect(x: tail.x - small / 2, y: tail.y - small / 2, width: small, height: small)
            drop.radius = small / 2
            drop.tint = palette.fillColor
        }

        number.frame = CGRect(x: 0, y: d / 2 - 8, width: d, height: 30)
        total.frame = CGRect(x: 0, y: d / 2 - 22, width: d, height: 13)
        let label = "\(index) \(count) \(favorite) \(palette.ink) \(palette.accent) \(d)"
        guard label != labelled else { return }
        labelled = label
        number.string = String(format: count >= 100 ? "%03d" : "%02d", index + 1)
        total.string = "of \(count)"
        number.foregroundColor = palette.inkColor
        total.foregroundColor = palette.ink(0.7)
        number.contentsScale = scale
        total.contentsScale = scale
        // A star over the number marks a starred one.
        star.sublayers?.forEach { $0.removeFromSuperlayer() }
        if favorite {
            star.addSublayer(UI.symbol("star.fill", size: 9, color: palette.inkColor,
                                       center: CGPoint(x: d / 2, y: d / 2 + 25), scale: scale))
        }
    }
}
