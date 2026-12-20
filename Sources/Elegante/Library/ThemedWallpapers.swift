import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An image as the picker shows it: a file, optionally recolored.
struct Wallpaper: Hashable {
    let url: URL
    var theme: Theme? = nil
    /// Studio adjustments to what will be written.
    var look = Look.neutral
    /// Set for a desktop picture that was saved with adjustments. They aren't
    /// read back, but it isn't the same picture as the plain theme.
    var wasAdjusted = false

    var isRecolored: Bool { theme != nil || !look.isNeutral }
}

/// The recolored files set as desktop pictures. They live in Application Support,
/// not Caches, because macOS may purge Caches from under the desktop. Old ones
/// are kept: another Space may still be showing them.
enum ThemedWallpapers {
    private static let directory = ProcessInfo.processInfo.environment["ELEGANTE_SUPPORT_DIR"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Elegante", isDirectory: true)

    /// The saved copies no display is showing right now, with their notes.
    private static var spare: [URL] {
        let shown = Set(NSScreen.screens.compactMap {
            NSWorkspace.shared.desktopImageURL(for: $0)?.deletingPathExtension().lastPathComponent
        })
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter {
            ["png", "jpg", "json"].contains($0.pathExtension) && !shown.contains($0.deletingPathExtension().lastPathComponent)
        }
    }

    static var hasSavedCopies: Bool { FileManager.default.fileExists(atPath: directory.path) }

    static var spareBytes: Int {
        spare.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }

    /// Deletes them. Other Spaces still showing one will fall back to macOS's default.
    static func clearSpare() {
        spare.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    private struct Origin: Codable {
        let source: String
        var theme: String?
        var adjusted: Bool?
        var look: Look?
    }

    /// Writes (or reuses) a themed copy big enough for a display of the given
    /// pixel size, with a note of where it came from. Safe on any thread.
    /// `decoded` is the source already read at that size, which saves reading it again.
    static func create(_ source: URL, theme: Theme?, look: Look = .neutral, width: Int, height: Int,
                       decoded: CGImage? = nil) -> URL? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: source.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        // A new name whenever the result would differ, so macOS reloads it.
        let recipe = "\(source.path)|\(modified.timeIntervalSince1970)|\(ColorGrade.version)|\(width)x\(height)|\(look.signature)"
        let hash = SHA256.hash(data: Data(recipe.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        // Pixel art stays lossless: a PNG smaller than the screen. Full-size pictures
        // are written as JPEG, which is over ten times quicker than PNG.
        let lossless = source.pathExtension.lowercased() == "png" && pixelWidth(source) < width
        let name = "\(source.deletingPathExtension().lastPathComponent)-\(theme?.id ?? "adjusted")-\(hash)"
        let file = directory.appendingPathComponent("\(name).\(lossless ? "png" : "jpg")")
        let note = directory.appendingPathComponent("\(name).json")
        if FileManager.default.fileExists(atPath: file.path), FileManager.default.fileExists(atPath: note.path) {
            return file
        }

        return autoreleasepool { () -> URL? in
            guard let image = decoded ?? ThumbnailCache.downsample(source, tier: .screen(width: width, height: height)),
                  let bitmap = Bitmap(image, grade: ColorGrade(theme, look: look)) else { return nil }
            let data = NSMutableData()
            let type = lossless ? UTType.png : UTType.jpeg
            guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, bitmap.image,
                                       [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let origin = Origin(source: source.path, theme: theme?.id, adjusted: look.isNeutral ? nil : true,
                                    look: look.isNeutral ? nil : look)
                try JSONEncoder().encode(origin).write(to: note, options: .atomic)
                try (data as Data).write(to: file, options: .atomic)
            } catch {
                NSLog("Elegante: could not save the themed wallpaper: %@", error.localizedDescription)
                return nil
            }
            return file
        }
    }

    /// What a desktop picture really is: the source and theme behind a themed
    /// file, or just the file itself.
    static func origin(of url: URL) -> Wallpaper {
        guard url.resolvingSymlinksInPath().deletingLastPathComponent().path == directory.resolvingSymlinksInPath().path,
              let data = try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json")),
              let origin = try? JSONDecoder().decode(Origin.self, from: data)
        else { return Wallpaper(url: url) }
        return Wallpaper(url: URL(fileURLWithPath: origin.source), theme: origin.theme.flatMap(Theme.named),
                         look: origin.look ?? .neutral, wasAdjusted: origin.adjusted == true && origin.look == nil)
    }

    private static func pixelWidth(_ url: URL) -> Int {
        guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any]
        else { return 0 }
        return properties[kCGImagePropertyPixelWidth] as? Int ?? 0
    }

    /// The largest display's size in pixels, which themed files are written at.
    static var displayPixels: (width: Int, height: Int) {
        let sizes = NSScreen.screens.map { CGSize(width: $0.frame.width * $0.backingScaleFactor,
                                                  height: $0.frame.height * $0.backingScaleFactor) }
        return (Int(sizes.map(\.width).max() ?? 0), Int(sizes.map(\.height).max() ?? 0))
    }
}
