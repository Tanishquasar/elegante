import Accelerate
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A decoded image in a known layout (BGRA, sRGB, opaque) so that it can go to a
/// CALayer or a Metal texture without further conversion.
final class Bitmap {
    let image: CGImage
    /// Owned by `image`, so valid for as long as this object is.
    let pixels: UnsafeRawPointer
    let bytesPerRow: Int

    var width: Int { image.width }
    var height: Int { image.height }
    var bytes: Int { bytesPerRow * height }

    /// Converts with vImage, flattening any alpha over black. Drawing through a
    /// CGContext would leave a second decoded copy in CoreGraphics' cache.
    init?(_ source: CGImage, grade: ColorGrade? = nil) {
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              var format = vImage_CGImageFormat(bitsPerComponent: 8, bitsPerPixel: 32, colorSpace: space,
                                                bitmapInfo: CGBitmapInfo(rawValue: info)) else { return nil }
        // Mapped directly: malloc holds on to large freed blocks, which would
        // leave tens of megabytes behind after the picker closes.
        let rowBytes = (source.width * 4 + 63) & ~63
        let size = rowBytes * source.height
        guard let data = mmap(nil, size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0),
              data != MAP_FAILED else { return nil }
        guard let provider = CGDataProvider(dataInfo: nil, data: data, size: size, releaseData: { _, data, size in
            munmap(UnsafeMutableRawPointer(mutating: data), size)
        }) else {
            munmap(data, size)
            return nil
        }
        var buffer = vImage_Buffer(data: data, height: vImagePixelCount(source.height),
                                   width: vImagePixelCount(source.width), rowBytes: rowBytes)
        var black: [CGFloat] = [0, 0, 0]
        guard vImageBuffer_InitWithCGImage(&buffer, &format, &black, source,
                                           vImage_Flags(kvImageNoAllocate)) == kvImageNoError else { return nil }
        grade?.apply(to: data.assumingMemoryBound(to: UInt8.self), width: source.width, height: source.height,
                     bytesPerRow: rowBytes)
        guard let image = CGImage(
            width: source.width, height: source.height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: rowBytes, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        self.image = image
        self.pixels = UnsafeRawPointer(data)
        self.bytesPerRow = rowBytes
    }
}

/// Two tiers of decoded images, held only for what the picker currently shows:
/// small thumbnails, and screen-sized images around the focus. Both are also
/// written to ~/Library/Caches/elegante. All methods are main-thread only.
final class ThumbnailCache {
    enum Tier: Hashable {
        case thumb
        case screen(width: Int, height: Int)
    }

    private struct Request: Hashable {
        let wallpaper: Wallpaper
        let tier: Tier
    }

    static let thumbPixels = 480
    private static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("elegante", isDirectory: true)

    /// Called on the main thread whenever a requested image arrives.
    var onLoad: (() -> Void)?

    private let recentThumbs = NSCache<NSString, Bitmap>()
    private var wanted: Set<Request> = []
    private var loaded: [Request: Bitmap] = [:]
    private var pending: [Request: Operation] = [:]
    private var failed: Set<Request> = []
    private let loader = OperationQueue()
    private let prewarmer = OperationQueue()

    init() {
        recentThumbs.totalCostLimit = 40 << 20
        loader.maxConcurrentOperationCount = 3
        loader.qualityOfService = .userInitiated
        prewarmer.maxConcurrentOperationCount = 1
        prewarmer.qualityOfService = .utility
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
    }

    // MARK: - Lookup

    private static func key(_ wallpaper: Wallpaper) -> NSString {
        "\(wallpaper.theme?.id ?? "")|\(wallpaper.look.signature)|\(wallpaper.url.path)" as NSString
    }

    func thumb(_ wallpaper: Wallpaper) -> Bitmap? {
        loaded[Request(wallpaper: wallpaper, tier: .thumb)] ?? recentThumbs.object(forKey: Self.key(wallpaper))
    }

    func screenImage(_ wallpaper: Wallpaper, width: Int, height: Int) -> Bitmap? {
        loaded[Request(wallpaper: wallpaper, tier: .screen(width: width, height: height))]
    }

    // MARK: - Loading

    /// Declares everything that should be in memory. Anything else is dropped,
    /// and queued loads that are no longer wanted are cancelled.
    /// `cards` are images at a smaller size than the screen, for the strip.
    func want(thumbs: [Wallpaper], screens: [Wallpaper], width: Int, height: Int,
              cards: [Wallpaper] = [], cardWidth: Int = 0, cardHeight: Int = 0,
              mids: [Wallpaper] = [], midWidth: Int = 0, midHeight: Int = 0) {
        let screenRequests = screens.map { Request(wallpaper: $0, tier: .screen(width: width, height: height)) }
        let cardRequests = cards.map { Request(wallpaper: $0, tier: .screen(width: cardWidth, height: cardHeight)) }
        // In-between sizes that only sharpen what's already showing, so they go last.
        let midRequests = mids.map { Request(wallpaper: $0, tier: .screen(width: midWidth, height: midHeight)) }
        let thumbRequests = thumbs.map { Request(wallpaper: $0, tier: .thumb) }
        wanted = Set(screenRequests).union(thumbRequests).union(cardRequests).union(midRequests)

        for (request, operation) in pending where !wanted.contains(request) {
            operation.cancel()
            pending[request] = nil
        }
        loaded = loaded.filter { wanted.contains($0.key) }

        // Thumbnails are cheap and fill placeholders, so they go first.
        for request in thumbRequests { enqueue(request, priority: .veryHigh) }
        for request in cardRequests { enqueue(request, priority: .high) }
        for request in screenRequests { enqueue(request, priority: .normal) }
        for request in midRequests { enqueue(request, priority: .low) }
    }

    /// Decodes thumbnails in parallel and waits, so the first frame has pictures.
    func loadThumbsNow(_ wallpapers: [Wallpaper]) {
        let missing = Array(Set(wallpapers.filter { thumb($0) == nil }))
        var results = [Bitmap?](repeating: nil, count: missing.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: missing.count) { i in
            let bitmap = autoreleasepool { load(missing[i], tier: .thumb) }
            lock.lock()
            results[i] = bitmap
            lock.unlock()
        }
        for (wallpaper, bitmap) in zip(missing, results) {
            if let bitmap { recentThumbs.setObject(bitmap, forKey: Self.key(wallpaper), cost: bitmap.bytes) }
        }
    }

    private func enqueue(_ request: Request, priority: Operation.QueuePriority) {
        guard loaded[request] == nil, pending[request] == nil, !failed.contains(request) else { return }
        if request.tier == .thumb, let hit = recentThumbs.object(forKey: Self.key(request.wallpaper)) {
            loaded[request] = hit
            return
        }
        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let operation, !operation.isCancelled else { return }
            let bitmap = autoreleasepool { self?.load(request.wallpaper, tier: request.tier) }
            DispatchQueue.main.async {
                guard let self, self.pending[request] === operation else { return }
                self.pending[request] = nil
                guard let bitmap else {
                    self.failed.insert(request)
                    return
                }
                self.loaded[request] = bitmap
                if request.tier == .thumb {
                    self.recentThumbs.setObject(bitmap, forKey: Self.key(request.wallpaper), cost: bitmap.bytes)
                }
                self.onLoad?()
            }
        }
        operation.queuePriority = priority
        pending[request] = operation
        loader.addOperation(operation)
    }

    /// Releases every decoded image.
    func purge() {
        loader.cancelAllOperations()
        pending = [:]
        wanted = []
        loaded = [:]
        failed = []
        recentThumbs.removeAllObjects()
        ColorGrade.purge()
    }

    /// Writes missing thumbnails to disk in the background; keeps nothing in memory.
    func prewarm(_ urls: [URL]) {
        prewarmer.cancelAllOperations()
        for url in urls {
            prewarmer.addOperation {
                autoreleasepool {
                    guard let file = Self.cacheFile(url, tier: .thumb),
                          !FileManager.default.fileExists(atPath: file.path),
                          let image = Self.downsample(url, tier: .thumb),
                          let bitmap = Bitmap(image) else { return }
                    Self.save(bitmap.image, to: file)
                }
            }
        }
        prewarmer.addBarrierBlock { malloc_zone_pressure_relief(nil, 0) }
    }

    // MARK: - Decoding (any thread)

    /// Themes are applied to the decoded original; only originals go to disk.
    private func load(_ wallpaper: Wallpaper, tier: Tier) -> Bitmap? {
        let grade = wallpaper.isRecolored ? ColorGrade(wallpaper.theme, look: wallpaper.look) : nil
        let url = wallpaper.url
        guard let file = Self.cacheFile(url, tier: tier) else { return nil } // source is gone
        // We keep our own copy, so ImageIO mustn't cache a second one.
        let uncached = [kCGImageSourceShouldCache: false] as CFDictionary
        if let source = CGImageSourceCreateWithURL(file as CFURL, uncached),
           let image = CGImageSourceCreateImageAtIndex(source, 0, uncached),
           let bitmap = Bitmap(image, grade: grade) {
            return bitmap
        }
        guard let image = Self.downsample(url, tier: tier), let original = Bitmap(image) else { return nil }
        Self.save(original.image, to: file)
        return grade == nil ? original : Bitmap(original.image, grade: grade)
    }

    /// The cache name covers the path and modification time, so edits invalidate it.
    private static func cacheFile(_ url: URL, tier: Tier) -> URL? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        let key = SHA256.hash(data: Data("\(url.path)|\(modified.timeIntervalSince1970)".utf8))
            .prefix(16).map { String(format: "%02x", $0) }.joined()
        let size: String
        switch tier {
        case .thumb: size = "\(thumbPixels)"
        case let .screen(width, height): size = "\(width)x\(height)"
        }
        return directory.appendingPathComponent("\(key)-\(size).jpg")
    }

    static func downsample(_ url: URL, tier: Tier) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        var maxPixels = thumbPixels
        if case let .screen(width, height) = tier {
            maxPixels = max(width, height)
            // Enough pixels to aspect-fill the screen, never more than the original.
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
               var w = properties[kCGImagePropertyPixelWidth] as? Double,
               var h = properties[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 {
                if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation >= 5 {
                    swap(&w, &h)
                }
                let scale = min(1, max(Double(width) / w, Double(height) / h))
                maxPixels = Int((max(w, h) * scale).rounded(.up))
            }
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    private static func save(_ image: CGImage, to file: URL) {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        if CGImageDestinationFinalize(destination) {
            try? (data as Data).write(to: file, options: .atomic)
        }
    }
}
