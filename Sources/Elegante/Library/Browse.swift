import Foundation

/// The broad color a wallpaper reads as.
enum ColorBucket: Int, CaseIterable, Codable {
    case red, orange, yellow, green, cyan, blue, purple, pink, gray

    var name: String { "\(self)".uppercased() }
}

enum LibraryFilter: Equatable {
    case all, favorites
    case color(ColorBucket)
}

enum LibrarySort: String, CaseIterable {
    case name, color, newest
}

enum Browse {
    /// The wallpapers to show, in order. `urls` arrive in name order.
    static func arrange(_ urls: [URL], filter: LibraryFilter, sort: LibrarySort,
                        favorites: Set<String>, color: (URL) -> ColorBucket?) -> [URL] {
        let kept: [URL]
        switch filter {
        case .all: kept = urls
        case .favorites: kept = urls.filter { favorites.contains($0.path) }
        case let .color(wanted): kept = urls.filter { color($0) == wanted }
        }
        // Ties keep name order.
        func ordered(_ key: (URL) -> Double) -> [URL] {
            kept.enumerated().map { (key($0.element), $0.offset, $0.element) }
                .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
        }
        switch sort {
        case .name: return kept
        case .color: return ordered { Double(color($0)?.rawValue ?? ColorBucket.allCases.count) }
        case .newest: return ordered {
            let values = try? $0.resourceValues(forKeys: [.addedToDirectoryDateKey, .contentModificationDateKey])
            return -((values?.addedToDirectoryDate ?? values?.contentModificationDate)?.timeIntervalSince1970 ?? 0)
        }
        }
    }
}
