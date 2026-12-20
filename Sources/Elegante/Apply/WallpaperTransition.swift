import AppKit
import ImageIO

/// A change of wallpaper with an effect, played on the desktop behind every
/// window: the new picture is set underneath while the old one comes apart over
/// it. It outlives the picker. Call from the main thread.
enum WallpaperTransition {
    private static var windows: [NSWindow] = []
    private static var views: [TransitionView] = []
    /// Bumped by each change, so an earlier one still preparing gives way.
    private static var generation = 0

    /// Only a plain still image can be drawn again and taken apart.
    static func canStart(on screen: NSScreen) -> Bool {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(source) == 1
    }

    /// Gets everything ready off the main thread (the themed file, both pictures),
    /// puts the old picture up over the desktop, then calls `ready` so the picker
    /// can fade off it, and plays the change. `decoded` is the source, if it has
    /// already been read at display size.
    static func begin(_ style: TransitionStyle, to chosen: Wallpaper, decoded: CGImage? = nil,
                      ready: @escaping () -> Void = {}) {
        generation += 1
        let current = generation
        let size = ThemedWallpapers.displayPixels
        let screens = NSScreen.screens.map { screen in
            (screen: screen, was: NSWorkspace.shared.desktopImageURL(for: screen),
             width: Int(screen.frame.width * screen.backingScaleFactor),
             height: Int(screen.frame.height * screen.backingScaleFactor))
        }
        DispatchQueue.global(qos: .userInteractive).async {
            let file = chosen.isRecolored
                ? ThemedWallpapers.create(chosen.url, theme: chosen.theme, look: chosen.look,
                                          width: size.width, height: size.height, decoded: decoded)
                : chosen.url
            var old = [CGImage?](repeating: nil, count: screens.count), new = old
            let lock = NSLock()
            DispatchQueue.concurrentPerform(iterations: screens.count * 2) { job in
                let index = job / 2, screen = screens[index]
                guard let url = job % 2 == 0 ? screen.was : file else { return }
                // The old picture is often the very source the picker is holding.
                let held = job % 2 == 0 && url.resolvingSymlinksInPath() == chosen.url.resolvingSymlinksInPath()
                    && screen.width == size.width && screen.height == size.height ? decoded : nil
                let image = held ?? CrossfadeWindow.picture(url, width: screen.width, height: screen.height)
                lock.lock()
                if job % 2 == 0 { old[index] = image } else { new[index] = image }
                lock.unlock()
            }
            DispatchQueue.main.async {
                guard current == generation else { return }
                guard let file else {
                    NSSound.beep()
                    return ready()
                }
                play(style, to: file, on: screens.map(\.screen), was: screens.map(\.was), old: old, new: new, ready: ready)
            }
        }
    }

    private static func play(_ style: TransitionStyle, to url: URL, on screens: [NSScreen], was: [URL?],
                             old: [CGImage?], new: [CGImage?], ready: @escaping () -> Void) {
        clear()
        // A copy of each screen's old picture, above where the new cover will be.
        var copies: [(window: NSWindow, screen: NSScreen)] = []
        for (index, screen) in screens.enumerated() {
            guard let url = was[index], let image = old[index],
                  let window = CrossfadeWindow.window(showing: url, on: screen, image: image) else { continue }
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 2)
            window.collectionBehavior = [.stationary, .ignoresCycle]
            copies.append((window, screen))
        }
        windows = copies.map(\.window)
        windows.forEach { $0.orderFrontRegardless() }
        CrossfadeWindow.cover(with: url, images: new)
        // Give the window server a moment to show both before the swap.
        let current = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard current == generation else { return ready() }
            WallpaperApplier.apply(url)
            ready()
            // The picker takes about this long to fade off.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                guard current == generation else { return }
                copies.forEach { run(style, in: $0.window, on: $0.screen) }
            }
        }
    }

    private static func run(_ style: TransitionStyle, in window: NSWindow, on screen: NSScreen) {
        let size = screen.frame.size, scale = screen.backingScaleFactor
        guard let content = window.contentView, let layer = content.layer,
              let bitmap = autoreleasepool(invoking: { picture(layer, size: size, scale: scale) }),
              let view = TransitionView(style: style, bitmap: bitmap, size: size, scale: scale)
        else { return remove(window) }
        // The first frame goes on top of the copy, which stays until the effect is
        // moving: there's never a moment with neither on screen.
        let underneath = layer.sublayers ?? []
        content.addSubview(view)
        view.showFirstFrame()
        views.append(view)
        view.run(moving: {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            underneath.forEach { $0.isHidden = true }
            layer.backgroundColor = nil
            CATransaction.commit()
        }, done: { remove(window) })
    }

    /// The window's content, fill color and all, at the screen's own pixels.
    private static func picture(_ layer: CALayer, size: CGSize, scale: CGFloat) -> Bitmap? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        layer.render(in: context)
        return context.makeImage().flatMap { Bitmap($0) }
    }

    /// Off screen at once, torn down a little later.
    private static func remove(_ window: NSWindow) {
        window.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let index = windows.firstIndex(of: window) else { return }
            windows.remove(at: index)
            discard(window)
            if windows.isEmpty { views = [] }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { malloc_zone_pressure_relief(nil, 0) }
        }
    }

    private static func discard(_ window: NSWindow) {
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    private static func clear() {
        views.forEach { $0.stop() }
        views = []
        windows.forEach(discard)
        windows = []
    }
}
