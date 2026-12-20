import AppKit
import simd

/// The colors of the controls, taken from the focused picture: dark glass with
/// white text over a dark picture, light glass with black text over a light
/// one, leaning to its hue.
struct UIPalette: Equatable {
    var isDark: Bool
    /// sRGB, straight alpha. `fill` is the glass's tint.
    var fill: SIMD4<Float>
    var ink: SIMD4<Float>
    var accent: SIMD4<Float>

    static let neutral = make(lightness: 0.3, hue: SIMD2(0, 0))

    var fillColor: CGColor { Self.color(fill) }
    var inkColor: CGColor { Self.color(ink) }
    var accentColor: CGColor { Self.color(accent) }
    func ink(_ alpha: Float) -> CGColor { Self.color(SIMD4(ink.x, ink.y, ink.z, alpha)) }

    static func color(_ c: SIMD4<Float>) -> CGColor {
        CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
    }

    /// `hue` is an Oklab a-b direction, zero for a gray picture.
    private static func make(lightness: Float, hue: SIMD2<Float>) -> UIPalette {
        func rgb(_ l: Float, _ chroma: Float, _ alpha: Float = 1) -> SIMD4<Float> {
            let c = simd_clamp(ColorGrade.srgb(SIMD3(l, hue.x * chroma, hue.y * chroma)),
                               SIMD3(repeating: 0), SIMD3(repeating: 1))
            return SIMD4(c.x, c.y, c.z, alpha)
        }
        // A gray picture has no hue to lend, so its accent is deep enough to stand out.
        let gray = hue == .zero
        return lightness < 0.62
            ? UIPalette(isDark: true, fill: rgb(0.22, 0.04, 0.38), ink: rgb(0.98, 0.008), accent: rgb(0.55, 0.13))
            : UIPalette(isDark: false, fill: rgb(0.97, 0.02, 0.6), ink: rgb(0.2, 0.025), accent: rgb(gray ? 0.32 : 0.52, 0.14))
    }

    static func of(_ bitmap: Bitmap) -> UIPalette {
        let pixels = bitmap.pixels.assumingMemoryBound(to: UInt8.self)
        let step = max(1, max(bitmap.width, bitmap.height) / 48)
        var light: Float = 0
        var hue = SIMD2<Float>.zero
        var count: Float = 0
        for y in stride(from: 0, to: bitmap.height, by: step) {
            for x in stride(from: 0, to: bitmap.width, by: step) {
                let p = pixels + y * bitmap.bytesPerRow + x * 4
                let lab = ColorGrade.oklab(SIMD3(Float(p[2]), Float(p[1]), Float(p[0])) / 255)
                light += lab.x
                // Stronger colors count for more.
                hue += SIMD2(lab.y, lab.z) * hypot(lab.y, lab.z)
                count += 1
            }
        }
        let length = simd_length(hue)
        return make(lightness: light / max(1, count), hue: length / max(1, count) > 0.0008 ? hue / length : .zero)
    }

    /// Part of the way to `other`; lands exactly once close.
    func mixed(_ other: UIPalette, _ t: Float) -> UIPalette {
        if simd_length(fill - other.fill) < 0.01 && simd_length(accent - other.accent) < 0.01 { return other }
        // A light-to-dark change swaps at once, or the text would pass through unreadable.
        if isDark != other.isDark { return other }
        return UIPalette(isDark: isDark, fill: simd_mix(fill, other.fill, SIMD4(repeating: t)),
                         ink: simd_mix(ink, other.ink, SIMD4(repeating: t)),
                         accent: simd_mix(accent, other.accent, SIMD4(repeating: t)))
    }
}
