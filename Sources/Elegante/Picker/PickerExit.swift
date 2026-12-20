import QuartzCore

/// The way out after applying: the picker, which by now looks exactly like the
/// new desktop, opens from the middle so windows and the Dock come back through
/// it. Core Animation runs it, so work on the main thread can't make it stutter.
enum PickerExit {
    static func run(on layer: CALayer, done: @escaping () -> Void) {
        let timing = CAMediaTimingFunction(controlPoints: 0.55, 0, 0.25, 1) // slow start
        let mask = CAGradientLayer()
        mask.type = .radial
        mask.frame = layer.bounds
        mask.startPoint = CGPoint(x: 0.5, y: 0.5)
        mask.endPoint = CGPoint(x: 1.25, y: 1.25) // reaches past the corners
        mask.colors = [CGColor(gray: 0, alpha: 0), CGColor(gray: 0, alpha: 0),
                       CGColor(gray: 0, alpha: 1), CGColor(gray: 0, alpha: 1)]
        mask.locations = [0, 0.8, 1, 1]

        let start = layer.convertTime(CACurrentMediaTime(), from: nil) + 0.08
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(done)
        layer.mask = mask
        layer.opacity = 0
        let open = CABasicAnimation(keyPath: "locations")
        open.fromValue = [0, 0, 0.001, 1]
        open.toValue = mask.locations
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        for animation in [open, fade] {
            // Let the cover underneath reach the screen first.
            animation.beginTime = start
            animation.fillMode = .backwards
            animation.duration = 0.6
            animation.timingFunction = timing
        }
        mask.add(open, forKey: "open")
        layer.add(fade, forKey: "fade")
        CATransaction.commit()
    }
}
