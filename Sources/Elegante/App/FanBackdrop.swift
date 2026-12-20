import AppKit

/// The welcome window's backdrop: the fan itself, made of the user's pictures
/// once a folder is chosen, and of colors until then. It turns a notch a step.
final class FanBackdrop: NSView {
    private static let count = 14
    private let wheel = CALayer()
    private var wedges: [CALayer] = []
    private var turn = 0.0
    private var loading = 0
    /// Where the hub sits, as fractions of the window.
    private let hub = CGPoint(x: 0.78, y: 0.5)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer!.backgroundColor = NSColor(srgbRed: 0.07, green: 0.06, blue: 0.11, alpha: 1).cgColor
        layer!.masksToBounds = true
        let center = CGPoint(x: frame.width * hub.x, y: frame.height * hub.y)
        let radius = hypot(max(center.x, frame.width - center.x), max(center.y, frame.height - center.y)) + 20
        wheel.frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        layer!.addSublayer(wheel)
        let angle = 2 * Double.pi / Double(Self.count)
        for index in 0..<Self.count {
            let from = Double(index) * angle
            let shape = CGMutablePath()
            shape.move(to: CGPoint(x: radius, y: radius))
            shape.addArc(center: CGPoint(x: radius, y: radius), radius: radius,
                         startAngle: from, endAngle: from + angle, clockwise: false)
            shape.closeSubpath()
            let mask = CAShapeLayer()
            mask.path = shape
            // The picture fills the wedge's own bounds, not the whole wheel.
            let wedge = CALayer(), picture = CALayer()
            wedge.frame = wheel.bounds
            wedge.mask = mask
            picture.frame = shape.boundingBox
            picture.contentsGravity = .resizeAspectFill
            picture.masksToBounds = true
            let hue = (0.62 + Double(index) / Double(Self.count) * 0.75).truncatingRemainder(dividingBy: 1)
            picture.backgroundColor = NSColor(hue: hue, saturation: 0.42,
                                              brightness: index % 2 == 0 ? 0.62 : 0.46, alpha: 1).cgColor
            wedge.addSublayer(picture)
            let edge = CAShapeLayer()
            edge.path = shape
            edge.fillColor = nil
            edge.strokeColor = CGColor(gray: 1, alpha: 0.3)
            edge.lineWidth = 2
            wedge.addSublayer(edge)
            wheel.addSublayer(wedge)
            wedges.append(picture)
        }
    }

    required init?(coder: NSCoder) { nil }

    /// Fills the wedges with these pictures, repeating them if there are few.
    func show(_ urls: [URL]) {
        loading += 1
        let generation = loading, count = Self.count
        guard !urls.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let pictures = urls.prefix(count).map { url in
                autoreleasepool { ThumbnailCache.downsample(url, tier: .thumb) }
            }
            DispatchQueue.main.async {
                guard let self, self.loading == generation else { return }
                for (index, wedge) in self.wedges.enumerated() {
                    let fade = CATransition()
                    fade.duration = UI.reducesMotion ? 0.1 : 0.35
                    fade.beginTime = CACurrentMediaTime() + Double(index) * (UI.reducesMotion ? 0 : 0.03)
                    fade.fillMode = .backwards
                    wedge.add(fade, forKey: "fill")
                    wedge.contents = pictures[index % pictures.count]
                }
            }
        }
    }

    /// Turns by this many wedges.
    func turn(_ notches: Int) {
        guard !UI.reducesMotion else { return }
        let from = turn
        turn += Double(notches) * 2 * .pi / Double(Self.count)
        let spring = CASpringAnimation(keyPath: "transform.rotation.z")
        spring.fromValue = wheel.presentation()?.value(forKeyPath: "transform.rotation.z") ?? from
        spring.toValue = turn
        spring.damping = 18
        spring.stiffness = 90
        spring.duration = spring.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wheel.setValue(turn, forKeyPath: "transform.rotation.z")
        CATransaction.commit()
        wheel.add(spring, forKey: "turn")
    }
}
