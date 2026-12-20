// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Elegante",
    platforms: [.macOS(.v14)],
    targets: [
        // Swift 5 language mode: the Carbon, AppKit and display-link callbacks
        // here are all main-thread and don't gain from strict concurrency.
        .executableTarget(name: "Elegante", swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
