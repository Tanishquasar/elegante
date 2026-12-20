import CoreGraphics
import Foundation
import simd

/// A well-known editor color scheme, used to recolor a wallpaper and to theme
/// the terminal. Light ones also invert the wallpaper's lightness.
struct Theme: Hashable {
    let id: String
    let name: String
    var isLight = false
    /// The whole palette, grays included: every color in a picture moves to the
    /// nearest of these. None means just invert.
    let colors: [UInt32]
    /// kitty's colors, in the order of `KittySync.keys`. Empty for none.
    let terminal: [UInt32]

    /// What the pinwheel shows.
    static let wheel = dark + light
    /// Every scheme with a palette, dark ones first.
    static let popular = (wheel + extras).filter { !$0.colors.isEmpty }.sorted { !$0.isLight && $1.isLight }

    static func named(_ id: String) -> Theme? { (wheel + extras).first { $0.id == id } }

    static func == (a: Theme, b: Theme) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Adjustments on top of a theme. They are never saved as preferences.
struct Look: Hashable, Codable {
    /// 0 is the picture without the palette (inverted, for light themes), 1 all of it.
    var strength: Float = 1
    /// -1 is gray, 1 twice as colorful.
    var saturation: Float = 0
    var contrast: Float = 0
    /// -1 cool, 1 warm.
    var warmth: Float = 0
    /// How widely neighboring palette colors blend, relative to lutgen's default.
    var softness: Float = 1
    /// Palette entries left out.
    var off: Set<Int> = []

    static let neutral = Look()
    var isNeutral: Bool { self == .neutral }

    /// Stable across launches, for naming files.
    var signature: String {
        isNeutral ? "" : String(format: "%.3f,%.3f,%.3f,%.3f,%.3f,", strength, saturation, contrast, warmth, softness)
            + off.sorted().map(String.init).joined(separator: ".")
    }
}

/// A theme baked into a 33³ color lookup table, by lutgen's method: each color
/// takes the hue of the nearest palette color, the table is blurred so that
/// neighbors blend, and lightness stays the picture's own. Then the look's
/// adjustments are applied.
struct ColorGrade {
    /// Bump when the math or a palette changes; it names the rendered files.
    static let version = 4

    static let side = 33
    /// How much lightness counts in finding the nearest palette color.
    private static let lightnessWeight: Float = 0.7
    /// lutgen's blur radius of 12 cells on its 144-wide table, in cells of this one.
    private static let sigma = 12 * Float(side - 1) / 143

    /// BGR triples, indexed by red, then green, then blue.
    let table: [UInt8]

    /// Leaves colors alone, unless a theme or a look says otherwise.
    init(_ theme: Theme?, look: Look = .neutral) {
        let base = Self.base(theme, softness: look.softness, off: look.off)
        var table = [UInt8](repeating: 0, count: base.cells.count * 3)
        for i in base.cells.indices {
            var color = base.themed[i]
            color = base.cells[i] + (color - base.cells[i]) * look.strength
            color.x = (color.x - 0.6) * (1 + 0.5 * look.contrast) + 0.6
            color.y *= 1 + look.saturation
            color.z *= 1 + look.saturation
            // Black stays black.
            let lit = simd_clamp(color.x * 2, 0, 1)
            color.y += 0.012 * look.warmth * lit
            color.z += 0.045 * look.warmth * lit
            let rgb = simd_clamp(Self.srgb(color), SIMD3(repeating: 0), SIMD3(repeating: 1)) * 255
            table[i * 3] = UInt8(rgb.z.rounded())
            table[i * 3 + 1] = UInt8(rgb.y.rounded())
            table[i * 3 + 2] = UInt8(rgb.x.rounded())
        }
        self.table = table
    }

    // MARK: - The palette stage

    /// The costly part, which most adjustments don't change: per cell, the
    /// color without the palette and with it, in Oklab.
    private struct Base {
        let cells: [SIMD3<Float>]
        let themed: [SIMD3<Float>]
    }

    private struct BaseKey: Hashable {
        let theme: String
        let softness: Float
        let off: Set<Int>
    }

    private static var bases: [(key: BaseKey, base: Base)] = []
    private static let lock = NSLock()

    private static func base(_ theme: Theme?, softness: Float, off: Set<Int>) -> Base {
        let key = BaseKey(theme: theme?.id ?? "", softness: softness, off: off)
        lock.lock()
        let hit = bases.first { $0.key == key }?.base
        lock.unlock()
        if let hit { return hit }

        let side = Self.side
        var cells = [SIMD3<Float>]()
        cells.reserveCapacity(side * side * side)
        for r in 0..<side {
            for g in 0..<side {
                for b in 0..<side {
                    cells.append(oklab(SIMD3(Float(r), Float(g), Float(b)) / Float(side - 1)))
                }
            }
        }
        if theme?.isLight == true { invert(&cells) }
        let base = Base(cells: cells, themed: theme.map { themed(cells, $0, softness: softness, off: off) } ?? cells)

        lock.lock()
        bases.append((key, base))
        if bases.count > 6 { bases.removeFirst() } // about a megabyte each
        lock.unlock()
        return base
    }

    /// Frees the palette stages; the picker does this as it closes.
    static func purge() {
        lock.lock()
        bases = []
        lock.unlock()
    }

    private static func invert(_ cells: inout [SIMD3<Float>]) {
        for i in cells.indices {
            let original = cells[i].x
            // Stops a little short of pure white and black.
            var lightness = 0.13 + 0.85 * (1 - original)
            // Bright colors mostly keep their lightness, so a blue sky doesn't turn navy.
            let colorful = simd_smoothstep(0.02, 0.09, simd_length(SIMD2(cells[i].y, cells[i].z)))
            lightness += max(0, original - lightness) * colorful * 0.85
            cells[i].x = lightness
        }
    }

    private static func themed(_ cells: [SIMD3<Float>], _ theme: Theme, softness: Float, off: Set<Int>) -> [SIMD3<Float>] {
        let weight = SIMD3<Float>(lightnessWeight, 1, 1)
        let palette = theme.colors.enumerated().filter { !off.contains($0.offset) }.map { oklab($0.element) }
        guard !palette.isEmpty else { return cells }
        let nearest = cells.map { cell in
            palette.min { simd_length_squared(($0 - cell) * weight) < simd_length_squared(($1 - cell) * weight) }!
        }
        return zip(cells, blurred(nearest, sigma: sigma * softness)).map { cell, hue in SIMD3(cell.x, hue.y, hue.z) }
    }

    /// A Gaussian blur along each axis of the table in turn.
    private static func blurred(_ table: [SIMD3<Float>], sigma: Float) -> [SIMD3<Float>] {
        guard sigma > 0.2 else { return table }
        let reach = Int((sigma * 3).rounded(.up))
        var kernel = (-reach...reach).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }
        let sum = kernel.reduce(0, +)
        kernel = kernel.map { $0 / sum }

        var source = table, result = table
        for stride in [1, side, side * side] {
            for i in source.indices {
                let at = i / stride % side
                var blend = SIMD3<Float>.zero
                for (k, weight) in kernel.enumerated() {
                    // Past an edge, the edge cell repeats.
                    let step = min(max(at + k - reach, 0), side - 1) - at
                    blend += source[i + step * stride] * weight
                }
                result[i] = blend
            }
            source = result
        }
        return result
    }

    /// Recolors BGRA pixels in place, interpolating within the table's tetrahedra.
    func apply(to pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) {
        let side = Self.side
        // For each 8-bit value: the grid cell it falls in and how far into it (of 256).
        let cells = (0..<256).map { min($0 * (side - 1) / 255, side - 2) }
        let fractions = (0..<256).map { ($0 * (side - 1) - cells[$0] * 255) * 256 / 255 }
        let stepR = side * side * 3, stepG = side * 3, stepB = 3
        let bands = max(1, min(height, ProcessInfo.processInfo.activeProcessorCount * 2))

        table.withUnsafeBufferPointer { table in
            DispatchQueue.concurrentPerform(iterations: bands) { band in
                for y in (height * band / bands)..<(height * (band + 1) / bands) {
                    var p = pixels + y * bytesPerRow
                    for _ in 0..<width {
                        let b = Int(p[0]), g = Int(p[1]), r = Int(p[2])
                        let base = cells[r] * stepR + cells[g] * stepG + cells[b] * stepB
                        var (f1, s1) = (fractions[r], stepR)
                        var (f2, s2) = (fractions[g], stepG)
                        var (f3, s3) = (fractions[b], stepB)
                        if f1 < f2 { (f1, s1, f2, s2) = (f2, s2, f1, s1) }
                        if f2 < f3 { (f2, s2, f3, s3) = (f3, s3, f2, s2) }
                        if f1 < f2 { (f1, s1, f2, s2) = (f2, s2, f1, s1) }
                        let c0 = base, c1 = c0 + s1, c2 = c1 + s2, c3 = c2 + s3
                        let w0 = 256 - f1, w1 = f1 - f2, w2 = f2 - f3, w3 = f3
                        for k in 0..<3 {
                            let sum = Int(table[c0 + k]) * w0 + Int(table[c1 + k]) * w1
                                + Int(table[c2 + k]) * w2 + Int(table[c3 + k]) * w3
                            p[k] = UInt8((sum + 128) >> 8)
                        }
                        p += 4
                    }
                }
            }
        }
    }

    // MARK: - Oklab

    static func oklab(_ hex: UInt32) -> SIMD3<Float> {
        oklab(SIMD3(Float(hex >> 16 & 0xFF), Float(hex >> 8 & 0xFF), Float(hex & 0xFF)) / 255)
    }

    static func oklab(_ c: SIMD3<Float>) -> SIMD3<Float> {
        func linear(_ v: Float) -> Float { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let r = linear(c.x), g = linear(c.y), b = linear(c.z)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return SIMD3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                     1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                     0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }

    static func srgb(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let l = pow(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, 3)
        let m = pow(c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, 3)
        let s = pow(c.x - 0.0894841775 * c.y - 1.2914855480 * c.z, 3)
        func encode(_ v: Float) -> Float { v <= 0.0031308 ? 12.92 * v : 1.055 * pow(max(v, 0), 1 / 2.4) - 0.055 }
        return SIMD3(encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                     encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                     encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}
