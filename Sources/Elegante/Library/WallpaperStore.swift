import Foundation

/// The still images in the wallpaper folder, in Finder name order.
final class WallpaperStore {
    private static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]
    private(set) var urls: [URL] = []

    func scan(_ folder: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        urls = files
            .filter { Self.extensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func index(of url: URL) -> Int? {
        let path = url.resolvingSymlinksInPath().path
        return urls.firstIndex { $0.resolvingSymlinksInPath().path == path }
    }
}
