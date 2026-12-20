import Foundation

/// One picture card. Points, origin bottom left.
struct Card {
    var item: Int
    var center: CGPoint
    var size: CGSize
    var radius: CGFloat
    /// Radians, counterclockwise.
    var angle: CGFloat = 0
    /// How much narrower the top is than the bottom, for a tipped-back card.
    var taper: CGFloat = 0
    /// Higher is drawn over lower.
    var depth: Double = 0
    var alpha: CGFloat = 1
    var dim: CGFloat = 0

    func contains(_ point: CGPoint) -> Bool {
        let dx = point.x - center.x, dy = point.y - center.y
        var x = dx * cos(angle) + dy * sin(angle)
        let y = -dx * sin(angle) + dy * cos(angle)
        x /= 1 - taper * max(-1, min(1, y / (size.height / 2))) * 0.5
        return abs(x) <= size.width / 2 && abs(y) <= size.height / 2
    }
}

struct CardContext {
    var scroll: Double
    /// The item the keyboard is on.
    var target: Int
    var count: Int
    var size: CGSize
    /// Items a second.
    var velocity: Double
    var dt = 0.0
    var still = false

    /// The items around the focus, at most `reach` each way and never the same
    /// wallpaper twice.
    func around(_ reach: Int) -> ClosedRange<Int> {
        let base = Int(scroll.rounded())
        return base - min(reach, (count - 1) / 2) ... base + min(reach, count / 2)
    }

    /// 1 on the focus, falling to 0 one item away.
    func focus(_ item: Int) -> CGFloat { CGFloat(max(0, 1 - abs(Double(item) - scroll))) }
}

protocol CardLayout: AnyObject {
    /// True while the layout is animating something of its own.
    var isMoving: Bool { get }
    /// True if each wallpaper has one place, so the ends don't join.
    var clamps: Bool { get }
    /// The items on show with the focus on `item`.
    func wanted(at item: Int, count: Int, size: CGSize) -> [Int]
    /// Every card to draw, in any order.
    func cards(_ context: CardContext) -> [Card]
    /// Items moved by an arrow key; `dy` is positive downward.
    func step(dx: Int, dy: Int, context: CardContext) -> Int
    /// Items moved by one notch of scrolling.
    func stride(_ context: CardContext) -> Int
}

extension CardLayout {
    var isMoving: Bool { false }
    var clamps: Bool { false }
    func wanted(at item: Int, count: Int, size: CGSize) -> [Int] {
        cards(CardContext(scroll: Double(item), target: item, count: count, size: size, velocity: 0)).map(\.item)
    }
    /// Single-file layouts take either pair of arrows.
    func step(dx: Int, dy: Int, context: CardContext) -> Int { dx + dy }
    func stride(_ context: CardContext) -> Int { 1 }
}

private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

/// A row of narrow cards with the focused one opened to 16:9. While it moves
/// the cards draw together and run into one another.
final class StripCards: CardLayout {
    static func height(_ size: CGSize) -> CGFloat { (size.height * 0.24).rounded() }

    func cards(_ c: CardContext) -> [Card] {
        let height = Self.height(c.size)
        let narrow = height * 0.3, focused = height * 16 / 9
        let gap = mix(12, 3, CGFloat(min(1, abs(c.velocity) / 9)))
        func width(_ item: Int) -> CGFloat { mix(narrow, focused, c.focus(item)) }
        func card(_ item: Int, _ x: CGFloat) -> Card {
            let w = width(item)
            return Card(item: item, center: CGPoint(x: x, y: c.size.height / 2), size: CGSize(width: w, height: height),
                        radius: mix(narrow / 2, 26, c.focus(item)), depth: Double(c.focus(item)))
        }
        // `scroll` sits between the centers of `base` and the next; hold it mid-screen.
        let base = Int(c.scroll.rounded(.down)), fraction = CGFloat(c.scroll - floor(c.scroll))
        let spacing = width(base) / 2 + gap + width(base + 1) / 2
        let baseX = c.size.width / 2 - fraction * spacing
        // A small library is shown once, not repeated across the screen.
        let range = c.around(15)
        var cards = [card(base, baseX)]
        var x = baseX + width(base) / 2 + gap, item = base + 1
        while x < c.size.width && cards.count < 26 && item <= max(range.upperBound, base + min(1, c.count - 1)) {
            cards.append(card(item, x + width(item) / 2))
            x += width(item) + gap
            item += 1
        }
        x = baseX - width(base) / 2 - gap
        item = base - 1
        while x > 0 && cards.count < 30 && item >= range.lowerBound {
            cards.append(card(item, x - width(item) / 2))
            x -= width(item) + gap
            item -= 1
        }
        return cards
    }
}

/// The focus in front, its neighbors receding to either side.
final class DepthCards: CardLayout {
    func cards(_ c: CardContext) -> [Card] {
        let width = min(c.size.width * 0.44, 780), height = width * 9 / 16
        return c.around(4).map { item in
            let n = Double(item) - c.scroll
            let scale = CGFloat(1 / (1 + 0.32 * abs(n)))
            let offset = CGFloat((n < 0 ? -1 : 1) * log(1 + 0.75 * abs(n)) / 0.75)
            return Card(item: item, center: CGPoint(x: c.size.width / 2 + offset * width * 0.5, y: c.size.height / 2),
                        size: CGSize(width: width * scale, height: height * scale), radius: 30 * scale,
                        depth: -abs(n), alpha: CGFloat(max(0, min(1, 4.6 - abs(n)))),
                        dim: CGFloat(min(0.6, 0.2 * abs(n))))
        }
    }
}

/// A tipped-back pile, like records in a crate, parted around the focus.
final class CollectionCards: CardLayout {
    func cards(_ c: CardContext) -> [Card] {
        let width = min(c.size.width * 0.38, 660), height = width * 9 / 16
        return c.around(4).map { item in
            let n = Double(item) - c.scroll
            let lift = CGFloat(c.focus(item))
            let away = CGFloat(max(-1, min(1, n)))
            let scale = mix(CGFloat(1 - 0.035 * abs(n)) * 0.9, 1, lift)
            // Later items sit lower and in front.
            let y = c.size.height / 2 - 60 - CGFloat(n) * height * 0.15 - away * height * 0.5
            return Card(item: item, center: CGPoint(x: c.size.width / 2, y: y),
                        size: CGSize(width: width * scale, height: height * scale * mix(0.62, 1, lift)),
                        radius: 24, taper: mix(0.22, 0, lift), depth: lift > 0.5 ? 10 : n,
                        
                        // Nothing see-through may lie on top: the front ones only fade on the way out.
                        alpha: CGFloat(max(0, min(1, n < 0 ? 3.5 + n : (4.5 - n) * 2))), dim: mix(CGFloat(min(0.55, 0.1 * abs(n) + 0.12)), 0, lift))
        }
    }
}

/// A grid. Every wallpaper has its own place, so it doesn't wrap. It keeps its
/// own springs: the focus lifts where it lands rather than travelling there
/// through every picture in between.
final class WallCards: CardLayout {
    private var top: Spring?
    private var lifts: [Int: Spring] = [:]
    private(set) var isMoving = false
    var clamps: Bool { true }

    static func columns(_ size: CGSize, count: Int) -> Int {
        min(max(1, count), max(3, min(5, Int(size.width / 320))))
    }

    private static func cell(_ size: CGSize) -> CGSize {
        let most = columns(size, count: 99)
        let width = (size.width * 0.84 - CGFloat(most - 1) * 16) / CGFloat(most)
        return CGSize(width: width, height: width * 9 / 16)
    }

    private static func rows(_ size: CGSize, count: Int) -> (all: Int, shown: Int) {
        let columns = columns(size, count: count), all = (count + columns - 1) / columns
        // The renderer draws 31 cards at most, and two rows can be half in view.
        let fits = min(Int(size.height * 0.66 / (cell(size).height + 16)), 31 / columns - 2)
        return (all, max(1, min(all, fits)))
    }

    /// The first row on show, with that of `item` kept near the middle.
    private static func first(_ item: Int, count: Int, size: CGSize) -> Double {
        let (all, shown) = rows(size, count: count)
        let row = item / columns(size, count: count)
        return Double(max(0, min(all - shown, row - (shown - 1) / 2)))
    }

    func wanted(at item: Int, count: Int, size: CGSize) -> [Int] {
        let columns = Self.columns(size, count: count)
        let start = Int(Self.first(item, count: count, size: size)) * columns
        let end = min(count, start + (Self.rows(size, count: count).shown + 1) * columns)
        return Array(max(0, start - columns)..<end)
    }

    func cards(_ c: CardContext) -> [Card] {
        let columns = Self.columns(c.size, count: c.count)
        let (_, shown) = Self.rows(c.size, count: c.count)
        let cell = Self.cell(c.size), gap: CGFloat = 16
        let goal = Self.first(c.target, count: c.count, size: c.size)
        var top = self.top ?? Spring(goal, omega: 14)
        top.target = goal
        if c.still { top = Spring(goal, omega: 14) }
        top.step(c.dt)
        self.top = top

        lifts = lifts.filter { $0.key == c.target || $0.value.value > 0.002 }
        if lifts[c.target] == nil {
            // Already up on the first frame.
            lifts[c.target] = Spring(lifts.isEmpty && c.dt == 0 ? 1 : 0, omega: 18)
        }
        for item in lifts.keys {
            lifts[item]!.target = item == c.target ? 1 : 0
            lifts[item]!.step(c.dt)
        }
        isMoving = !top.isSettled || !lifts.values.allSatisfy(\.isSettled)

        let block = CGFloat(columns) * (cell.width + gap) - gap
        let first = c.size.height / 2 + CGFloat(shown - 1) * (cell.height + gap) / 2 - 30
        return (0..<c.count).compactMap { item in
            let row = Double(item / columns) - top.value
            let alpha = CGFloat(max(0, min(1, min(row + 1, Double(shown) - row))))
            guard alpha > 0 else { return nil }
            let x = (c.size.width - block) / 2 + CGFloat(item % columns) * (cell.width + gap) + cell.width / 2
            let lift = CGFloat(lifts[item]?.value ?? 0)
            return Card(item: item, center: CGPoint(x: x, y: first - CGFloat(row) * (cell.height + gap)),
                        size: CGSize(width: cell.width * (1 + 0.1 * lift), height: cell.height * (1 + 0.1 * lift)),
                        radius: 20, depth: Double(lift), alpha: alpha, dim: 0.18 * (1 - lift))
        }
    }

    func step(dx: Int, dy: Int, context c: CardContext) -> Int {
        let target = c.target + dx + dy * Self.columns(c.size, count: c.count)
        return max(0, min(c.count - 1, target)) - c.target
    }

    func stride(_ c: CardContext) -> Int { Self.columns(c.size, count: c.count) }
}

/// A hand of cards fanned out from below the screen.
final class HandCards: CardLayout {
    func cards(_ c: CardContext) -> [Card] {
        let width = min(280, c.size.width * 0.17), height = width * 1.45
        let reach = c.size.height * 1.15
        let pivot = CGPoint(x: c.size.width / 2, y: c.size.height * 0.46 - reach)
        return c.around(3).map { item in
            let n = Double(item) - c.scroll
            let lift = c.focus(item)
            let angle = CGFloat(n) * 0.135
            let out = reach + 70 * lift
            let scale = 1 + 0.2 * lift
            return Card(item: item, center: CGPoint(x: pivot.x + out * sin(angle), y: pivot.y + out * cos(angle)),
                        size: CGSize(width: width * scale, height: height * scale), radius: 26, angle: -angle * (1 - lift),
                        depth: Double(lift) * 10 - abs(n), alpha: CGFloat(max(0, min(1, 3.6 - abs(n)))),
                        dim: 0.15 * (1 - lift))
        }
    }
}
