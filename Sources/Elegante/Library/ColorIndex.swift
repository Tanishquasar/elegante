import Foundation
import simd

/// Each wallpaper's color bucket, worked out once in the background and kept on
/// disk. Call from the main thread.
final class ColorIndex {
    static let shared = ColorIndex()

    private static let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("elegante/colors.json")

    /// Keyed by path and modification time, so edits are looked at again.
    private var known: [String: ColorBucket]
    private let queue = OperationQueue()
    /// Called when a batch has finished.
    var onUpdate: (() -> Void)?

    private init() {
        known = (try? Data(contentsOf: Self.file))
            .flatMap { try? JSONDecoder().decode([String: ColorBucket].self, from: $0) } ?? [:]
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .utility
    }

    private static func key(_ url: URL) -> String {
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return "\(url.path)|\(modified?.timeIntervalSince1970 ?? 0)"
    }

    func bucket(_ url: URL) -> ColorBucket? { known[Self.key(url)] }

    func scan(_ urls: [URL]) {
        queue.cancelAllOperations()
        let missing = urls.map { ($0, Self.key($0)) }.filter { known[$0.1] == nil }
        guard !missing.isEmpty else { return }
        for (i, (url, key)) in missing.enumerated() {
            queue.addOperation { [weak self] in
                let found = autoreleasepool { Self.classify(url) }
                DispatchQueue.main.async {
                    guard let self, let found else { return }
                    self.known[key] = found
                    // Show progress now and then on a big folder.
                    if i % 40 == 39 || i == missing.count - 1 { self.save() }
                }
            }
        }
        queue.addBarrierBlock { malloc_zone_pressure_relief(nil, 0) }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? JSONEncoder().encode(known).write(to: Self.file, options: .atomic)
        onUpdate?()
    }

    /// Colorful pixels vote; a picture with hardly any is gray.
    static func classify(_ url: URL) -> ColorBucket? {
        guard let image = ThumbnailCache.downsample(url, tier: .thumb), let bitmap = Bitmap(image) else { return nil }
        let pixels = bitmap.pixels.assumingMemoryBound(to: UInt8.self)
        let step = max(1, max(bitmap.width, bitmap.height) / 96)
        var votes = [Float](repeating: 0, count: ColorBucket.gray.rawValue)
        var sampled = 0, colorful = 0
        for y in stride(from: 0, to: bitmap.height, by: step) {
            for x in stride(from: 0, to: bitmap.width, by: step) {
                let p = pixels + y * bitmap.bytesPerRow + x * 4
                let lab = ColorGrade.oklab(SIMD3(Float(p[2]), Float(p[1]), Float(p[0])) / 255)
                sampled += 1
                let chroma = simd_length(SIMD2(lab.y, lab.z))
                guard chroma > 0.04, lab.x > 0.2 else { continue }
                colorful += 1
                votes[bucket(hue: atan2(lab.z, lab.y) * 180 / .pi).rawValue] += chroma
            }
        }
        guard sampled > 0 else { return nil }
        if colorful < sampled / 10 { return .gray }
        return votes.indices.max { votes[$0] < votes[$1] }.flatMap(ColorBucket.init)
    }

    /// Oklab hue in degrees.
    private static func bucket(hue: Float) -> ColorBucket {
        switch (hue + 360).truncatingRemainder(dividingBy: 360) {
        case 10..<45: return .red
        case 45..<85: return .orange
        case 85..<120: return .yellow
        case 120..<170: return .green
        case 170..<230: return .cyan
        case 230..<285: return .blue
        case 285..<330: return .purple
        default: return .pink
        }
    }
}
