import QuartzCore

/// Everything a layout needs to draw one frame.
struct PickerState {
    /// Continuous position in items; unbounded, wraps around the library.
    var scroll: Double
    /// 0 closed … 1 open.
    var open: Double
    /// 0 … 1 as the focused item grows to fill the screen on apply.
    var expand: Double
    var isClosing: Bool
    var size: CGSize
    var scale: CGFloat
    /// Only the fan uses this.
    var fan: FanHub
    /// Paths of the starred wallpapers.
    var favorites: Set<String> = []
    /// The item the keyboard is on, and how fast `scroll` is moving.
    var target = 0
    var velocity = 0.0
    var dt = 0.0
    /// Reduce Motion: things fade where they are.
    var still = false
    var palette = UIPalette.neutral
    /// 0 … 1 as the fan turns out of the way of a new wallpaper.
    var spin = 0.0
    /// Replaces the focused theme's colors, for the pinwheel's adjustments and the studio.
    var grade: Grade? = nil
    /// 0 … 1 as the studio takes over the screen.
    var studio = 0.0
    /// Where the studio's before and after meet, as a fraction of the width.
    var split = 0.0
}

/// A theme with its adjustments.
struct Grade: Equatable {
    var theme: Theme?
    var look: Look
}

/// The images behind item numbers. An item is any integer; it wraps.
struct PickerImages {
    var items: [Wallpaper]
    let cache: ThumbnailCache
    let pixelWidth: Int
    let pixelHeight: Int

    func index(_ item: Int) -> Int {
        let count = items.count
        return ((item % count) + count) % count
    }

    func wallpaper(_ item: Int) -> Wallpaper { items[index(item)] }

    func thumb(_ item: Int) -> Bitmap? { cache.thumb(wallpaper(item)) }

    func screenImage(_ item: Int) -> Bitmap? {
        cache.screenImage(wallpaper(item), width: pixelWidth, height: pixelHeight)
    }

    /// An image sized for a focused card.
    func card(_ item: Int, size: (width: Int, height: Int)) -> Bitmap? {
        cache.screenImage(wallpaper(item), width: size.width, height: size.height)
    }

    /// Half the screen's size: for cards, and fan wedges wide enough to show a thumbnail's blur.
    var halfSize: (width: Int, height: Int) { (pixelWidth / 2, pixelHeight / 2) }

    /// The sharpest image available right now.
    func best(_ item: Int) -> Bitmap? { screenImage(item) ?? card(item, size: halfSize) ?? thumb(item) }
}

protocol PickerScene: AnyObject {
    var layer: CALayer { get }
    /// Draws a frame. Returns true if it wants another one even with nothing moving.
    func render(_ state: PickerState, images: PickerImages) -> Bool
    /// The item under a point (view coordinates) in the last rendered frame.
    func item(at point: CGPoint) -> Int?
    /// The items that will be on show with the focus on `item`.
    func wanted(at item: Int, count: Int, size: CGSize) -> [Int]
    /// Controls on glass that belong to this scene.
    var chrome: ChromeView? { get }
}

extension PickerScene {
    var chrome: ChromeView? { nil }
}
