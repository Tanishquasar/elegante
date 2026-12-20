import Foundation

/// Where the fan's hub sits and which way it opens. Points are view
/// coordinates (origin bottom left); angles are world radians, so π is left.
struct FanHub: Equatable {
    var point: CGPoint
    var facing: Double
    /// How far the wedges are fanned out from their usual half circle.
    var spread = 1.0

    /// How close to an edge the hub starts turning toward it, as a fraction of
    /// the screen height.
    private static let reach = 0.25
    private static let snapDistance = 24.0
    /// Wider than the badge's inset from the edge: a hub that looks like it's on
    /// an edge must be on it, or the fan quietly becomes a full wheel.
    private static let edgeDistance = 64.0

    /// The hub kept on screen, caught by nearby halves, thirds and edges.
    static func snapped(_ point: CGPoint, in size: CGSize) -> CGPoint {
        func snap(_ value: Double, _ length: Double) -> Double {
            let inside = min(length, max(0, value))
            for edge in [0, length] where abs(inside - edge) <= edgeDistance { return edge }
            for line in [length / 3, length / 2, length * 2 / 3] where abs(inside - line) <= snapDistance { return line }
            return inside
        }
        return CGPoint(x: snap(point.x, size.width), y: snap(point.y, size.height))
    }

    /// Away from whatever edges are near; left when none are.
    static func facing(at point: CGPoint, in size: CGSize) -> Double {
        let span = size.height * reach
        func weight(_ distance: Double) -> Double { max(0, 1 - distance / span) }
        let left = weight(point.x), right = weight(size.width - point.x)
        let bottom = weight(point.y), top = weight(size.height - point.y)
        let rest = 1 - max(left, right, bottom, top)
        let x = left - right - rest, y = bottom - top
        return hypot(x, y) < 0.2 ? .pi : atan2(y, x)
    }

    /// The angle either side of `facing` the fan must reach to cover the screen.
    func cover(in size: CGSize) -> Double {
        let inset = min(point.x, size.width - point.x, point.y, size.height - point.y)
        if inset > 0.5 { return .pi }
        var widest = 0.0
        for corner in [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height),
                       CGPoint(x: size.width, y: size.height)]
        where hypot(corner.x - point.x, corner.y - point.y) > 1 {
            widest = max(widest, abs(angle(to: corner)))
        }
        return widest
    }

    /// Wedges come and go at the ends of the fan as it turns, so the ends have to
    /// stay off screen. 1 on a straight edge or corner, 2 (a full wheel) inside.
    func idealSpread(in size: CGSize) -> Double {
        max(1, cover(in: size) * 180 / .pi / FanLayout.angle(atOffset: Double(FanLayout.reach)))
    }

    /// A point's angle in the fan's own terms: 0 along `facing`, clockwise positive.
    func angle(to target: CGPoint) -> Double {
        let turn = facing - atan2(target.y - point.y, target.x - point.x)
        return atan2(sin(turn), cos(turn))
    }

    /// The badge sits on the hub, pulled in far enough to stay on screen.
    func badgeCenter(in size: CGSize, diameter: CGFloat) -> CGPoint {
        let inset = diameter / 2 + 6
        return CGPoint(x: min(size.width - inset, max(inset, point.x)),
                       y: min(size.height - inset, max(inset, point.y)))
    }
}
