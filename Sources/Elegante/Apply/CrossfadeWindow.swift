import AppKit
import ImageIO

/// Covers the desktop with the old wallpaper, swaps underneath, then fades out.
enum CrossfadeWindow {
    private static var windows: [NSWindow] = []

    /// Shows `url` just above the desktop picture for a few seconds, so that
    /// nothing can uncover the old one while macOS is still loading the new.
    /// `images` are the picture already decoded for each screen, in order.
    static func cover(with url: URL, images: [CGImage?] = []) {
        windows.forEach(discard)
        let cover = NSScreen.screens.enumerated().compactMap { index, screen in
            window(showing: url, on: screen, asSet: true, image: index < images.count ? images[index] : nil)
        }
        // The current Space only: the others keep their own wallpaper.
        cover.forEach { $0.collectionBehavior = [.stationary, .ignoresCycle] }
        windows = cover
        cover.forEach { $0.orderFrontRegardless() }
        CATransaction.flush()
        // Removing it can't be seen once the desktop underneath matches.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { remove(cover) }
    }

    static func apply(_ url: URL) {
        windows.forEach { $0.close() }
        windows = NSScreen.screens.compactMap { screen in
            NSWorkspace.shared.desktopImageURL(for: screen).flatMap { window(showing: $0, on: screen) }
        }
        windows.forEach { $0.orderFrontRegardless() }
        CATransaction.flush()

        // Give the window server a moment to show the cover before the swap.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            WallpaperApplier.apply(url)
            // The call returns before WallpaperAgent has redrawn.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { fadeOut(windows) }
        }
    }

    /// Taken off screen in one step: fading it out and closing it at once made
    /// the screen blink. It's torn down a little later.
    private static func remove(_ cover: [NSWindow]) {
        cover.forEach { $0.orderOut(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            cover.forEach(discard)
            windows.removeAll { window in cover.contains(window) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { malloc_zone_pressure_relief(nil, 0) }
        }
    }

    private static func discard(_ window: NSWindow) {
        window.orderOut(nil) // off screen before anything is taken out of it
        window.contentView = nil // lets go of the picture at once
        window.close()
    }

    private static func fadeOut(_ fading: [NSWindow]) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.6
            fading.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: {
            fading.forEach(discard)
            windows.removeAll { window in fading.contains(window) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { malloc_zone_pressure_relief(nil, 0) }
        })
    }

    /// A still image decoded to cover that many pixels. Safe on any thread.
    static func picture(_ url: URL, width: Int, height: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) == 1 else { return nil }
        // Copied into our own buffer, which goes back to the system with its window.
        return autoreleasepool {
            ThumbnailCache.downsample(url, tier: .screen(width: width, height: height)).flatMap { Bitmap($0)?.image }
        }
    }

    /// A window drawing `url` the way the desktop does, or would once
    /// `WallpaperApplier` has set it. Nil when it isn't a plain still image
    /// (dynamic, aerial, rotating folder).
    static func window(showing url: URL, on screen: NSScreen, asSet: Bool = false,
                       image decoded: CGImage? = nil) -> NSWindow? {
        let workspace = NSWorkspace.shared
        let scale = screen.backingScaleFactor
        guard let image = decoded ?? picture(url, width: Int(screen.frame.width * scale),
                                             height: Int(screen.frame.height * scale)) else { return nil }

        let options = workspace.desktopImageOptions(for: screen) ?? [:]
        let set = (options[.imageScaling] as? NSNumber).flatMap { NSImageScaling(rawValue: $0.uintValue) }
        let scaling = (asSet ? nil : set) ?? .scaleProportionallyUpOrDown
        let clipping = asSet || (options[.allowClipping] as? NSNumber)?.boolValue ?? false
        let fill = (options[.fillColor] as? NSColor) ?? .black

        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        // Nothing but the picture: a window's own background is near black.
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.animationBehavior = .none
        window.setFrame(screen.frame, display: false)

        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        let layer = view.layer!
        if !asSet { layer.backgroundColor = fill.cgColor } // the cover fills the screen
        layer.masksToBounds = true
        let picture = CALayer()
        picture.frame = view.bounds
        picture.contents = image
        picture.contentsScale = scale
        switch scaling {
        case .scaleAxesIndependently: picture.contentsGravity = .resize
        case .scaleNone: picture.contentsGravity = .center
        default: picture.contentsGravity = clipping ? .resizeAspectFill : .resizeAspect
        }
        layer.addSublayer(picture)
        window.contentView = view
        return window
    }
}
