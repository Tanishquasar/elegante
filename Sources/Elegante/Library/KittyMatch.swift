import CoreGraphics
import Foundation
import simd

/// Ranks the popular terminal schemes by how well their colors sit with a picture.
enum KittyMatch {
    static func ranked(_ url: URL) -> [Theme] {
        guard let image = ThumbnailCache.downsample(url, tier: .thumb), let bitmap = Bitmap(image) else { return [] }
        let pixels = bitmap.pixels.assumingMemoryBound(to: UInt8.self)
        let step = max(1, max(bitmap.width, bitmap.height) / 80)
        var colors: [SIMD3<Float>] = []
        for y in stride(from: 0, to: bitmap.height, by: step) {
            for x in stride(from: 0, to: bitmap.width, by: step) {
                let p = pixels + y * bitmap.bytesPerRow + x * 4
                colors.append(ColorGrade.oklab(SIMD3(Float(p[2]), Float(p[1]), Float(p[0])) / 255))
            }
        }
        guard !colors.isEmpty else { return [] }

        // The terminal sits translucent over the wallpaper, so a light scheme
        // needs a light picture and the other way round.
        let byLightness = colors.sorted { $0.x < $1.x }
        let light = byLightness[byLightness.count / 2].x > 0.63
        // What a background should resemble: the picture's darkest (or lightest) part.
        let third = light ? byLightness.suffix(colors.count / 3 + 1) : byLightness.prefix(colors.count / 3 + 1)
        let ground = third.reduce(SIMD3<Float>.zero, +) / Float(third.count)

        // The picture's colors, as a hue histogram of its colorful pixels.
        var accents = [(color: SIMD3<Float>, weight: Float)](repeating: (.zero, 0), count: 12)
        for color in colors {
            let chroma = simd_length(SIMD2(color.y, color.z))
            guard chroma > 0.035 else { continue }
            let bin = Int((atan2(color.z, color.y) / (2 * .pi) + 0.5) * 12) % 12
            accents[bin].color += color * chroma
            accents[bin].weight += chroma
        }
        let total = accents.reduce(0) { $0 + $1.weight }
        let leading = accents.max { $0.weight < $1.weight }!
        let dominant = leading.weight > 0 ? leading.color / leading.weight : ground
        // How much of the score accents get: little for a nearly gray picture.
        let colorfulness = min(1, total / Float(colors.count) / 0.05)

        func score(_ theme: Theme) -> Float {
            let background = ColorGrade.oklab(theme.terminal[0])
            let groundGap = simd_length((background - ground) * SIMD3(0.5, 2.5, 2.5))
            // Red to cyan, normal and bright.
            let palette = (1...6).flatMap { [theme.terminal[13 + $0], theme.terminal[21 + $0]] }.map { ColorGrade.oklab($0) }
            var accentGap: Float = 0
            var strength: Float = 0
            for (sum, weight) in accents where weight > total * 0.03 {
                let color = sum / weight
                accentGap += weight * palette.map { simd_length(($0 - color) * SIMD3(0.4, 1, 1)) }.min()!
                strength += weight
            }
            // A vivid scheme for a vivid picture, a soft one for a muted one.
            let vividness = palette.reduce(0) { $0 + simd_length(SIMD2($1.y, $1.z)) } / Float(palette.count)
            let picture = strength > 0 ? accents.reduce(0) { $0 + simd_length(SIMD2($1.color.y, $1.color.z)) } / total : 0
            // A background tinted like the picture's main color.
            let hue = SIMD2(dominant.y, dominant.z) * 0.3
            let tintGap = simd_length(SIMD2(background.y, background.z) - hue) * 2 * colorfulness
            return groundGap + tintGap + (strength > 0 ? accentGap / strength * 1.4 * colorfulness : 0) + abs(vividness - picture) * 0.8
        }

        return Theme.popular
            .filter { $0.isLight == light && !$0.terminal.isEmpty }
            .map { ($0, score($0)) }
            .sorted { $0.1 < $1.1 }
            .map(\.0)
    }
}
