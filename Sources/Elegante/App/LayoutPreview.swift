import AppKit

/// A card layout running behind the welcome, so choosing one shows it. It has
/// its own picture cache: the real picker may open over this window.
final class LayoutPreview: NSView {
    private let cache = ThumbnailCache()
    private let backdrop = CALayer()
    /// Where the scene goes: centred on the part of the window the card leaves free.
    private let stage = CALayer()
    private var renderer: CardRenderer?
    private var images: PickerImages?
    private var scroll = Spring(0, omega: 9)
    private var link: CADisplayLink?
    private var stepper: Timer?
    private var last: CFTimeInterval?
    private var dirty = true

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer!.masksToBounds = true
        layer!.backgroundColor = NSColor(srgbRed: 0.07, green: 0.06, blue: 0.11, alpha: 1).cgColor
        backdrop.frame = bounds
        backdrop.contentsGravity = .resizeAspectFill
        backdrop.opacity = 0.35
        layer!.addSublayer(backdrop)
        stage.frame = CGRect(x: 414, y: 0, width: 510, height: bounds.height)
        layer!.addSublayer(stage)
        cache.onLoad = { [weak self] in self?.redraw() }
    }

    required init?(coder: NSCoder) { nil }

    /// Starts showing `style`, or stops for the fan, which the window draws itself.
    func show(_ style: PickerStyle?, pictures: [URL]) {
        renderer?.layer.removeFromSuperlayer()
        renderer = nil
        isHidden = true
        stepper?.invalidate()
        link?.invalidate()
        link = nil
        guard let cards = style?.cardLayout, !pictures.isEmpty else { return cache.purge() }
        isHidden = false
        let scale = window?.backingScaleFactor ?? 2
        images = PickerImages(items: pictures.map { Wallpaper(url: $0) }, cache: cache,
                              pixelWidth: Int(bounds.width * scale), pixelHeight: Int(bounds.height * scale))
        let renderer = CardRenderer(cards)
        self.renderer = renderer
        stage.addSublayer(renderer.layer)
        scroll = Spring(Double(min(pictures.count / 2, 4)), omega: 9)
        want()
        // The picture behind, soft because it's a small one drawn large.
        backdrop.contents = images?.best(Int(scroll.target))?.image
        link = displayLink(target: self, selector: #selector(tick))
        link?.add(to: .main, forMode: .common)
        if !UI.reducesMotion {
            let timer = Timer(timeInterval: 1.8, repeats: true) { [weak self] _ in self?.step() }
            RunLoop.main.add(timer, forMode: .common)
            stepper = timer
        }
        redraw()
    }

    func stop() { show(nil, pictures: []) }

    private func step() {
        guard let images, let renderer else { return }
        let next = Int(scroll.target) + 1
        // A layout with fixed places starts over at the end.
        scroll.target = Double(renderer.layout.clamps ? next % images.items.count : next)
        want()
        redraw()
    }

    private func want() {
        guard let images, let renderer else { return }
        let there = Int(scroll.target)
        let visible = renderer.wanted(at: there, count: images.items.count, size: stage.bounds.size).map(images.wallpaper)
        cache.loadThumbsNow(visible)
        cache.want(thumbs: visible, screens: [], width: images.pixelWidth, height: images.pixelHeight,
                   cards: [there - 1, there, there + 1].map(images.wallpaper),
                   cardWidth: images.halfSize.width, cardHeight: images.halfSize.height)
    }

    private func redraw() {
        dirty = true
        link?.isPaused = false
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let renderer, let images else { return }
        let dt = min(last.map { link.timestamp - $0 } ?? link.duration, 1.0 / 30)
        last = link.timestamp
        dirty = false
        scroll.step(dt)
        var state = PickerState(scroll: scroll.value, open: 1, expand: 0, isClosing: false, size: stage.bounds.size,
                                scale: window?.backingScaleFactor ?? 2,
                                fan: FanHub(point: .zero, facing: .pi, spread: 1))
        state.target = Int(scroll.target)
        state.velocity = scroll.velocity
        state.dt = dt
        state.still = UI.reducesMotion
        if backdrop.contents == nil { backdrop.contents = images.best(state.target)?.image }
        if !renderer.render(state, images: images), scroll.isSettled, !dirty {
            link.isPaused = true
            last = nil
        }
    }
}
