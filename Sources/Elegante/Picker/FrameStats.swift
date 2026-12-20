import Foundation

/// Debug frame pacing, enabled with ELEGANTE_FRAMESTATS=1.
struct FrameStats {
    static let enabled = ProcessInfo.processInfo.environment["ELEGANTE_FRAMESTATS"] == "1"

    private var frames = 0
    private var slow = 0
    private var worst = 0.0

    mutating func record(interval: Double, refresh: Double) {
        frames += 1
        worst = max(worst, interval)
        if interval > refresh * 1.5 { slow += 1 }
    }

    func report() {
        Self.log(String(format: "frames=%d slow=%d worst=%.1fms", frames, slow, worst * 1000))
    }

    static func log(_ message: String) {
        if enabled { fputs("Elegante: \(message)\n", stderr) }
    }
}
