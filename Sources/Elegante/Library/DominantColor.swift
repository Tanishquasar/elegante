import CoreGraphics
import Foundation
import simd

/// The hue that covers most of a wallpaper, made light enough to tint icons with.
enum DominantColor {
    private static let bins = 24

    static func of(_ url: URL) -> CGColor? {
        guard let image = ThumbnailCache.downsample(url, tier: .thumb), let bitmap = Bitmap(image) else { return nil }
        let pixels = bitmap.pixels.assumingMemoryBound(to: UInt8.self)
        let step = max(1, max(bitmap.width, bitmap.height) / 96)

        // Colorful pixels vote for their hue, stronger colors counting for more.
        var votes = [Float](repeating: 0, count: bins)
        var sums = [SIMD3<Float>](repeating: .zero, count: bins)
        var total = SIMD3<Float>.zero
        var sampled = 0, colorful = 0
        for y in stride(from: 0, to: bitmap.height, by: step) {
            for x in stride(from: 0, to: bitmap.width, by: step) {
                let p = pixels + y * bitmap.bytesPerRow + x * 4
                let color = ColorGrade.oklab(SIMD3(Float(p[2]), Float(p[1]), Float(p[0])) / 255)
                total += color
                sampled += 1
                let chroma = simd_length(SIMD2(color.y, color.z))
                guard chroma > 0.03, color.x > 0.15 else { continue }
                let bin = Int((atan2(color.z, color.y) / (2 * .pi) + 0.5) * Float(bins)) % bins
                votes[bin] += chroma
                sums[bin] += color * chroma
                colorful += 1
            }
        }
        guard sampled > 0 else { return nil }

        var color: SIMD3<Float>
        // Hardly any color means a gray picture, which gets a near-neutral tint.
        if colorful < sampled / 20 {
            color = total / Float(sampled)
        } else {
            let around = { (bin: Int) in [bin + bins - 1, bin, bin + 1].map { $0 % bins } }
            let best = (0..<bins).max { a, b in
                around(a).reduce(0) { $0 + votes[$1] } < around(b).reduce(0) { $0 + votes[$1] }
            }!
            color = around(best).reduce(.zero) { $0 + sums[$1] } / around(best).reduce(0) { $0 + votes[$1] }
            // Vivid enough to read as that color.
            let chroma = simd_length(SIMD2(color.y, color.z))
            let scale = simd_clamp(chroma, 0.08, 0.14) / chroma
            color.y *= scale
            color.z *= scale
        }
        // A dark sky is still "blue", but as a tint it would leave icons black.
        color.x = simd_clamp(color.x, 0.68, 0.82)

        let rgb = simd_clamp(ColorGrade.srgb(color), SIMD3(repeating: 0), SIMD3(repeating: 1))
        return CGColor(srgbRed: CGFloat(rgb.x), green: CGFloat(rgb.y), blue: CGFloat(rgb.z), alpha: 1)
    }
}
