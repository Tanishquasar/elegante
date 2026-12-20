import Foundation

/// Pure fan geometry. Angles are in radians around the hub: 0 points the way
/// the fan faces, positive is clockwise (up, when it faces left). Higher items
/// sit on the negative side of the focus.
struct FanLayout {
    /// Wedges laid out on each side of the focus.
    static let reach = 10
    /// How far the focused wedge's edges go when it takes over the screen.
    private static let fullAngle = 95.0
    /// Past half a turn by enough that no seam shows where the two ends meet.
    private static let allRound = 200.0

    /// Ascending; `items[j]` lies between `boundaries[j]` and `boundaries[j + 1]`.
    let boundaries: [Float]
    let items: [Int]

    /// `spread` fans the wedges out from their usual half circle. `cover` is how far each side has to reach to fill the screen.
    init(scroll: Double, open: Double, expand: Double, spread: Double = 1, cover: Double = .pi / 2) {
        let base = Int(scroll.rounded())
        let items = (-Self.reach...Self.reach).reversed().map { base + $0 }
        var degrees = items.map { -Self.angle(atOffset: Double($0) - scroll + 0.5) }
        degrees.append(-Self.angle(atOffset: Double(items.last!) - scroll - 0.5))

        degrees = degrees.map { $0 * spread }
        let needed = cover * 180 / .pi
        let everywhere = needed > 179
        // The outermost wedges stretch over whatever the others don't reach.
        let end = everywhere ? Self.allRound : needed
        degrees[0] = min(degrees[0], -end)
        degrees[degrees.count - 1] = max(degrees[degrees.count - 1], end)

        if expand > 0 {
            let full = everywhere ? Self.allRound : max(Self.fullAngle, needed + 5)
            let focus = Self.reach // position of `base` in the reversed list
            for j in degrees.indices {
                let edge = j <= focus ? -full : full
                degrees[j] += (edge - degrees[j]) * expand
            }
        }

        // Unfold from the hub line, swinging slightly past rest and back.
        let swing = -18 * (1 - open) * (1 - 3 * open)
        self.boundaries = degrees.map { Float(($0 * open + swing) * .pi / 180) }
        self.items = items
    }

    /// Angle in degrees of the point `u` items away from the focus. Wedges are
    /// 34° at the focus, then 18°, 10°, and 6° from there on, which reaches
    /// past 90° on each side within `reach`.
    static func angle(atOffset u: Double) -> Double {
        // Monotone cubic through knots at half-integers, so rotation is smooth.
        func knot(_ k: Int) -> Double {
            if k < 0 { return -knot(-k - 1) }
            switch k {
            case 0: return 17
            case 1: return 35
            default: return 45 + 6 * Double(k - 2)
            }
        }
        func tangent(_ k: Int) -> Double {
            let a = knot(k) - knot(k - 1), b = knot(k + 1) - knot(k)
            return 2 * a * b / (a + b)
        }
        let k = Int((u - 0.5).rounded(.down))
        let t = u - 0.5 - Double(k)
        let t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * knot(k) + (t3 - 2 * t2 + t) * tangent(k)
            + (-2 * t3 + 3 * t2) * knot(k + 1) + (t3 - t2) * tangent(k + 1)
    }

    func item(atAngle angle: Float) -> Int? {
        for j in items.indices where angle >= boundaries[j] && angle < boundaries[j + 1] {
            return items[j]
        }
        return nil
    }
}
