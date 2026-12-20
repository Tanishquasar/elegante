import Foundation

/// Pure pinwheel geometry. Angles are in radians, clockwise from twelve o'clock,
/// before the wheel is turned and the blades are swirled.
struct PinwheelLayout {
    /// The focused blade's share of the turn, in degrees. The rest is split evenly.
    private static let focusAngle = 140.0
    /// How far a blade trails behind, from the hub to the farthest corner.
    static let twist: Float = 0.55
    /// The hub sits this far down the screen, which leaves the top to the preview.
    static let hubDepth = 0.7

    /// `count + 1` ascending boundaries; blade `i` lies between `i` and `i + 1`.
    let boundaries: [Float]
    let focus: Int
    /// The angle that belongs at twelve o'clock. Glides between blades' middles.
    let top: Float

    init(count: Int, scroll: Double) {
        let position = (scroll.truncatingRemainder(dividingBy: Double(count)) + Double(count))
            .truncatingRemainder(dividingBy: Double(count))
        let narrow = (360 - Self.focusAngle) / Double(count - 1)
        var angle = 0.0
        var boundaries: [Float] = [0]
        for i in 0..<count {
            // Two neighboring blades share the focus while moving.
            let distance = abs(Double(i) - position)
            let weight = max(0, 1 - min(distance, Double(count) - distance))
            angle += narrow + (Self.focusAngle - narrow) * weight
            boundaries.append(Float(angle * .pi / 180))
        }
        self.boundaries = boundaries
        focus = Int(position.rounded()) % count

        let before = Int(position) % count, after = (before + 1) % count
        let middle = { (i: Int) in (boundaries[i] + boundaries[i + 1]) / 2 }
        let from = middle(before), to = middle(after) + (after < before ? 2 * .pi : 0)
        top = from + (to - from) * Float(position - position.rounded(.down))
    }

    /// The hub in view coordinates, y up.
    static func hub(in size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2, y: size.height * (1 - hubDepth))
    }

    /// From the hub to the farthest corner.
    static func radius(in size: CGSize) -> CGFloat {
        hypot(size.width / 2, size.height * hubDepth)
    }

    /// The turn that stands the focused blade upright. Its swirl means it can only
    /// be exactly upright at one distance; this picks one well inside the preview.
    func spin(in size: CGSize, twist: Float) -> Float {
        -top - twist * Float(size.height * Self.hubDepth * 0.6 / Self.radius(in: size))
    }

    /// The blade under a point in view coordinates, once at rest.
    func blade(at point: CGPoint, in size: CGSize) -> Int {
        let hub = Self.hub(in: size)
        let dx = point.x - hub.x, dy = point.y - hub.y
        let turn = 2 * Double.pi
        var angle = atan2(dx, dy) - Double(spin(in: size, twist: Self.twist))
            - Double(Self.twist) * Double(hypot(dx, dy) / Self.radius(in: size))
        angle = (angle.truncatingRemainder(dividingBy: turn) + turn).truncatingRemainder(dividingBy: turn)
        return boundaries.dropFirst().firstIndex { Float(angle) < $0 }.map { $0 - 1 } ?? boundaries.count - 2
    }
}
