import AppKit

enum WallpaperApplier {
    /// Sets `url` on every display (the current Space of each), filling the screen,
    /// and tints icons and the
    /// chosen terminal to match.
    static func apply(_ url: URL) {
        let workspace = NSWorkspace.shared
        for screen in NSScreen.screens {
            // Start from the current options so the user's fill color survives.
            var options = workspace.desktopImageOptions(for: screen) ?? [:]
            options[.imageScaling] = NSImageScaling.scaleProportionallyUpOrDown.rawValue
            options[.allowClipping] = true
            do {
                try workspace.setDesktopImageURL(url, for: screen, options: options)
            } catch {
                NSLog("Elegante: could not set wallpaper on %@: %@", screen.localizedName, error.localizedDescription)
            }
        }
        IconTint.match(url)
        Terminal.match(url)
    }
}
