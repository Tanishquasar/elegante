import AppKit

/// Owns the picker while it is open. Nothing exists while it is closed.
final class PickerController: NSObject, NSWindowDelegate {
    private enum Phase {
        case browsing
        /// The focused item is growing to fill the screen.
        case expanding
        /// A desktop transition is being made ready; the picker stays up until it is.
        case handoff
        /// The wallpaper has been set and the picker is dissolving off it.
        case exiting
        case closing
    }

    private let store: WallpaperStore
    private let cache: ThumbnailCache

    /// Asked to open with no pictures to show.
    var onEmptyLibrary: () -> Void = {}

    private var panel: PickerPanel?
    private var view: PickerView?
    private var scene: PickerScene?
    private var images: PickerImages?
    /// Every wallpaper, those the filter shows in their order, and the one on
    /// this screen's desktop.
    private var all: [Wallpaper] = []
    private var library: [Wallpaper] = []
    private var active: Wallpaper?
    /// True while the items are themed variants of the active wallpaper.
    private var inThemes = false
    /// Stays underneath while a screen-covering scene opens over it.
    private var outgoing: CALayer?
    /// The file to set once the expand animation has covered the screen.
    private var prepared: URL?
    private var studio: Studio?
    /// The pinwheel's ⌥-scroll adjustment, for the one blade it was made on.
    private var tune = Look.neutral
    private var tuneItem = 0
    private var hub = CGPoint.zero
    private var facing = Spring(.pi, omega: 14)
    private var spread = Spring(1, omega: 14)
    /// Where the pointer and the hub were when a drag of the hub began.
    private var hubDrag: (pointer: CGPoint, hub: CGPoint)?
    private var filter = LibraryFilter.all
    private var favorites: Set<String> = []
    private var colors: [URL: ColorBucket] = [:]
    /// The glass over the picture, and where the scene's and studio's go in it.
    private var chrome: ChromeView?
    private let sceneChrome = ChromeView()
    private let studioChrome = ChromeView()
    private var dock: Dock?
    private var details: DetailsPanel?
    private var shownDetails: (url: URL, facts: CardDetails)?
    private var detailsOpen = Spring(0, omega: 15)
    private var palette = UIPalette.neutral
    private var palettes: [String: UIPalette] = [:]
    /// When the fan starts turning out of the way, once the new wallpaper is set.
    private var spinStarted: CFTimeInterval?
    /// Trackpad movement not yet worth a row of the wall.
    private var scrolled = 0.0
    private var backdrop: NSVisualEffectView?
    /// Room taken by the menu bar or the notch.
    private var topInset: CGFloat = 0
    private var applyStarted: CFTimeInterval = 0
    private var link: CADisplayLink?
    private var phase = Phase.browsing

    private var scroll = Spring(0, omega: 16)
    private var openness = Spring(0, omega: 13)
    private var expand = Spring(0, omega: 18)
    /// Snaps to the nearest item shortly after scrolling stops.
    private var snapTimer: Timer?
    private var wantedKey: [Int] = []
    private var needsRender = false
    private var lastTimestamp: CFTimeInterval?
    /// Set until the first frame is drawn, for the latency log.
    private var openedAt: CFTimeInterval?
    private var openStarted: CFTimeInterval = 0
    private var stats = FrameStats()

    init(store: WallpaperStore, cache: ThumbnailCache) {
        self.store = store
        self.cache = cache
        super.init()
        cache.onLoad = { [weak self] in self?.redraw() }
        ColorIndex.shared.onUpdate = { [weak self] in
            guard let self, self.panel != nil else { return }
            self.readColors()
            self.redraw()
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func toggle() {
        switch (panel, phase) {
        case (nil, _): open()
        case (_, .browsing): close()
        case (_, .closing), (_, .exiting):
            tearDown()
            open()
        default: break // mid-apply
        }
    }

    // MARK: - Lifecycle

    func open() {
        guard panel == nil else { return }
        let started = CACurrentMediaTime()
        store.scan(Settings.folder)
        let mouse = NSEvent.mouseLocation
        guard !store.urls.isEmpty else { return onEmptyLibrary() }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }

        // A themed desktop picture counts as its source, so it's found in the list.
        let desktop = NSWorkspace.shared.desktopImageURL(for: screen).map(ThemedWallpapers.origin)
        let activeIndex = desktop.flatMap { store.index(of: $0.url) }
        // Each wallpaper as it was last applied; the one on the desktop as it really is.
        all = store.urls.map(Edits.wallpaper)
        if let activeIndex, let desktop {
            all[activeIndex].theme = desktop.theme
            all[activeIndex].look = desktop.look
            all[activeIndex].wasAdjusted = desktop.wasAdjusted
        }
        active = activeIndex.map { all[$0] }
        inThemes = false
        filter = .all
        favorites = Settings.favorites
        readColors()
        ColorIndex.shared.scan(store.urls)
        library = arranged(filter)
        let current = active.flatMap { active in library.firstIndex { $0.url == active.url } } ?? 0

        let scale = screen.backingScaleFactor
        let images = PickerImages(items: library, cache: cache,
                                  pixelWidth: Int(screen.frame.width * scale),
                                  pixelHeight: Int(screen.frame.height * scale))
        self.images = images
        scroll = Spring(Double(current), omega: 16)
        openness = Spring(0, omega: 13)
        openness.target = 1
        expand = Spring(0, omega: 18)
        let saved = Settings.fanHub, size = screen.frame.size
        hub = FanHub.snapped(CGPoint(x: saved.x * size.width, y: saved.y * size.height), in: size)
        facing = Spring(FanHub.facing(at: hub, in: size), omega: 14)
        hubDrag = nil
        spread = Spring(FanHub(point: hub, facing: facing.value).idealSpread(in: size), omega: 14)
        phase = .browsing
        wantedKey = []
        openedAt = started
        openStarted = started
        stats = FrameStats()
        cache.loadThumbsNow(wanted(at: current))
        updateWanted()

        let panel = PickerPanel(screen: screen)
        panel.delegate = self
        let view = PickerView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.onCommand = { [weak self] in self?.perform($0) }
        view.onScroll = { [weak self] in self?.scroll($0, option: $1, at: $2) }
        view.onPointer = { [weak self] in self?.pointer($0, at: $1) }
        let container = NSView(frame: view.frame)
        let backdrop = NSVisualEffectView(frame: view.frame)
        backdrop.material = .fullScreenUI
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.alphaValue = 0
        backdrop.isHidden = true
        container.addSubview(backdrop)
        container.addSubview(view)
        panel.contentView = container
        self.backdrop = backdrop
        topInset = max(screen.safeAreaInsets.top, screen.frame.maxY - screen.visibleFrame.maxY)
        let chrome = ChromeView(frame: view.frame)
        let dock = Dock()
        let details = DetailsPanel()
        for child in [sceneChrome, dock.view, studioChrome, details.view] {
            child.frame = view.frame
            chrome.addSubview(child)
        }
        container.addSubview(chrome)
        self.chrome = chrome
        self.dock = dock
        self.details = details
        shownDetails = nil
        detailsOpen = Spring(0, omega: 15)
        spinStarted = nil
        scrolled = 0
        self.panel = panel
        self.view = view
        installScene()
        wantedKey = []
        updateWanted()

        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(view)

        let link = view.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTimestamp = nil
    }

    func close() {
        guard panel != nil, phase != .closing else { return }
        phase = .closing
        snapTimer?.invalidate()
        dropOutgoing()
        studio?.dismiss()
        openness.target = 0
        openness.omega = 20
        redraw()
    }

    private func tearDown() {
        stats.report()
        snapTimer?.invalidate()
        link?.invalidate() // the link retains its target
        link = nil
        panel?.delegate = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
        view = nil
        scene = nil
        images = nil
        studio = nil
        tune = .neutral
        outgoing = nil
        for child in sceneChrome.subviews + studioChrome.subviews { child.removeFromSuperview() }
        chrome = nil
        dock = nil
        details = nil
        shownDetails = nil
        palettes = [:]
        spinStarted = nil
        backdrop = nil
        all = []
        colors = [:]
        library = []
        active = nil
        prepared = nil
        inThemes = false
        phase = .browsing
        cache.purge()
        // Hand freed pages back so idle memory returns to where it was.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { malloc_zone_pressure_relief(nil, 0) }
    }

    /// The pinwheel for themes, otherwise the chosen style.
    private func installScene(keepingPrevious: Bool = false) {
        dropOutgoing()
        if keepingPrevious { outgoing = self.scene?.layer } else { self.scene?.layer.removeFromSuperlayer() }
        let scene: PickerScene
        if inThemes {
            scene = PinwheelRenderer()
        } else {
            if let cards = Settings.style.cardLayout {
                scene = CardRenderer(cards)
            } else {
                scene = FanRenderer()
            }
            // Only layouts with fixed places need the number kept in range.
            if Settings.style.cardLayout?.clamps == true, let images {
                scroll = Spring(Double(images.index(Int(scroll.target.rounded()))), omega: 16)
            }
        }
        sceneChrome.subviews.forEach { $0.removeFromSuperview() }
        if let glass = scene.chrome {
            glass.frame = view!.bounds
            sceneChrome.addSubview(glass)
        }
        scene.layer.frame = view!.bounds
        view!.layer!.addSublayer(scene.layer)
        self.scene = scene
    }

    private func dropOutgoing() {
        outgoing?.removeFromSuperlayer()
        outgoing = nil
    }

    func windowDidResignKey(_ notification: Notification) {
        guard phase == .browsing, let panel else { return }
        guard CACurrentMediaTime() - openStarted < 0.5 else {
            close()
            return
        }
        // Another app bound to the same hotkey (a launcher, say) can grab the
        // keyboard as the panel appears. Claim it again; give up if that fails.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel === panel, self.phase == .browsing else { return }
            panel.makeKey()
            if !panel.isKeyWindow { self.close() }
        }
    }

    @objc private func screensChanged() {
        if panel != nil { tearDown() }
    }

    // MARK: - Input

    private func perform(_ command: PickerCommand) {
        guard phase == .browsing else { return }
        if detailsOpen.target > 0, case .cancel = command {
            closeDetails()
            return
        }
        if let studio = openStudio {
            switch command {
            case let .horizontal(by): studio.move(by)
            case let .vertical(by): studio.adjust(Float(-by))
            case let .character(character): character == "e" ? leaveStudio() : studio.key(character)
            case let .compare(on): studio.compare(on)
            case .apply: apply()
            case .cancel: leaveStudio()
            case .switchStyle: break
            }
            redraw()
            return
        }
        switch command {
        case .character("e"):
            if inThemes { enterStudio() }
        case let .character(character):
            if !inThemes { browse(character) }
        case .compare:
            break
        // Each style browses along the arrows that match its shape; the pinwheel takes all four.
        case let .vertical(by):
            if inThemes { step(by) } else { arrow(dx: 0, dy: by) }
        case let .horizontal(by):
            if inThemes { step(by) } else { arrow(dx: by, dy: 0) }
        case .apply:
            apply()
        case .switchStyle:
            if !inThemes { cycleStyle() }
        case .cancel:
            if inThemes { leaveThemes() } else { close() }
        }
    }

    /// The keys of the fan and strip.
    private func browse(_ character: Character) {
        switch character {
        case "0": setFilter(.all)
        case "1"..."9":
            guard let number = character.wholeNumberValue, shownColors.indices.contains(number - 1) else { return }
            let bucket = shownColors[number - 1]
            setFilter(filter == .color(bucket) ? .all : .color(bucket))
        case "g": setFilter(filter == .favorites ? .all : .favorites)
        case "f": toggleFavorite()
        case "r": showRandom()
        case "i": toggleDetails()
        case "t" where Settings.style == .fan, "b" where Settings.style == .fan:
            NSSound.beep() // neither applies to the fan, and its chips aren't there
        case "o", "t", "b":
            perform(character == "o" ? .sort : character == "t" ? .transition : .backdrop)
        default: break
        }
    }

    private func perform(_ action: Dock.Action) {
        switch action {
        case let .layout(style): setStyle(style)
        case .nextLayout: cycleStyle()
        case let .filter(filter): setFilter(filter)
        case .sort:
            let orders = LibrarySort.allCases
            Settings.sortOrder = orders[(orders.firstIndex(of: Settings.sortOrder)! + 1) % orders.count]
            refresh()
        case .random: showRandom()
        case .star: toggleFavorite()
        case .details: toggleDetails()
        case .transition: Settings.transition = Settings.transition.next
        case .backdrop: Settings.blursBackdrop.toggle()
        }
        redraw()
    }

    // MARK: - Filters, favorites, random

    private func readColors() {
        colors = [:]
        for wallpaper in all { colors[wallpaper.url] = ColorIndex.shared.bucket(wallpaper.url) }
    }

    private func arranged(_ filter: LibraryFilter) -> [Wallpaper] {
        let byURL = Dictionary(all.map { ($0.url, $0) }, uniquingKeysWith: { first, _ in first })
        return Browse.arrange(all.map(\.url), filter: filter, sort: Settings.sortOrder, favorites: favorites,
                              color: { colors[$0] }).compactMap { byURL[$0] }
    }

    /// The colors that have wallpapers, in chip and number-key order.
    private var shownColors: [ColorBucket] {
        let present = Set(colors.values)
        return ColorBucket.allCases.filter(present.contains)
    }

    private var focused: Wallpaper? { images.map { $0.wallpaper(Int(scroll.target.rounded())) } }

    /// Refused when it would leave nothing to show.
    private func setFilter(_ new: LibraryFilter) {
        guard !inThemes, new != filter else { return }
        guard !arranged(new).isEmpty else {
            NSSound.beep()
            return
        }
        filter = new
        refresh()
    }

    /// Rebuilds the list, staying on the focused wallpaper if it's still there.
    private func refresh() {
        let here = focused?.url
        var list = arranged(filter)
        if list.isEmpty {
            filter = .all
            list = arranged(filter)
        }
        library = list
        show(list, focus: list.firstIndex { $0.url == here } ?? 0)
    }

    private func toggleFavorite() {
        guard !inThemes, let path = focused?.url.path else { return }
        if favorites.remove(path) == nil { favorites.insert(path) }
        Settings.favorites = favorites
        if filter == .favorites { refresh() }
        redraw()
    }

    /// Turns to another of those on show, for Return to apply or R to try again.
    private func showRandom() {
        guard !inThemes, images != nil, !library.isEmpty else { return }
        let here = Int(scroll.target.rounded()), count = library.count
        let at = ((here % count) + count) % count
        guard let pick = library.indices.filter({ $0 != at && library[$0].url != active?.url }).randomElement()
        else {
            NSSound.beep()
            return
        }
        // The short way round, jumping most of a long way.
        var turn = (pick - at + count) % count
        if turn > count / 2 { turn -= count }
        if clamps { turn = pick - here }
        snapTimer?.invalidate()
        if !clamps && abs(turn) > 8 { scroll = Spring(Double(here + turn - 8 * turn.signum()), omega: 16) }
        move(to: here + turn)
        // Pictures for the whole way there, so none passes by blank.
        let landing = here + turn
        cache.loadThumbsNow(wanted(at: landing) + (-8...8).map { images!.wallpaper(landing + $0) })
        redraw()
    }

    /// From the menu: opens the picker and turns to a random one.
    func openRandom() {
        open()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, self.panel != nil, self.phase == .browsing else { return }
            self.showRandom()
        }
    }

    // MARK: - Details

    private func toggleDetails() {
        guard !inThemes, let wallpaper = focused else { return }
        if detailsOpen.target > 0 { return closeDetails() }
        snapTimer?.invalidate()
        move(to: Int(scroll.target.rounded()))
        shownDetails = (wallpaper.url, CardDetails(wallpaper.url))
        detailsOpen.target = 1
        redraw()
    }

    private func closeDetails() {
        detailsOpen.target = 0
        redraw()
    }

    private func perform(_ action: CardAction) {
        switch action {
        case .apply: apply()
        case .favorite: toggleFavorite()
        case .reveal:
            guard let url = shownDetails?.url else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            close()
        }
    }

    // MARK: - Moving

    /// The wall gives each wallpaper one place; the rest wrap round.
    private var clamps: Bool { !inThemes && Settings.style.cardLayout?.clamps == true }

    private func move(to item: Int) {
        guard clamps, let count = images?.items.count else {
            scroll.target = Double(item)
            return
        }
        // Lands at once: the layout animates the focus itself.
        scroll = Spring(Double(max(0, min(count - 1, item))), omega: 16)
    }

    private func step(_ by: Int) {
        snapTimer?.invalidate()
        move(to: Int(scroll.target.rounded()) + by)
        redraw()
    }

    private func cardContext() -> CardContext? {
        guard let images, let view else { return nil }
        let target = Int(scroll.target.rounded())
        return CardContext(scroll: scroll.value, target: target, count: images.items.count,
                           size: view.bounds.size, velocity: 0)
    }

    private func arrow(dx: Int, dy: Int) {
        if let renderer = scene as? CardRenderer, let context = cardContext() {
            step(renderer.layout.step(dx: dx, dy: dy, context: context))
        } else {
            stepFan(dx: Double(dx), dy: Double(-dy))
        }
    }

    /// An arrow moves toward the wedge lying that way, whichever way the fan faces.
    private func stepFan(dx: Double, dy: Double) {
        // Higher items lie a quarter turn on from the way it faces.
        let along = dx * -sin(facing.target) + dy * cos(facing.target)
        if abs(along) > 0.5 { step(along > 0 ? 1 : -1) }
    }

    private func cycleStyle() {
        let styles = PickerStyle.allCases
        let current = styles.firstIndex(of: Settings.style) ?? 0
        setStyle(styles[(current + 1) % styles.count])
    }

    private func setStyle(_ style: PickerStyle) {
        guard !inThemes, style != Settings.style else { return }
        Settings.style = style
        snapTimer?.invalidate()
        scroll.target = scroll.target.rounded()
        openness = Spring(0, omega: 13)
        openness.target = 1
        installScene()
        wantedKey = []
        updateWanted()
        redraw()
    }

    private func scroll(_ items: Double, option: Bool, at point: CGPoint) {
        guard phase == .browsing else { return }
        if let studio = openStudio {
            studio.scroll(items, at: point)
            redraw()
        } else if inThemes && option {
            turnStrength(items)
        } else {
            scrub(items)
        }
    }

    /// ⌥-scroll: how much of the focused theme to use.
    private func turnStrength(_ items: Double) {
        let item = Int(scroll.target.rounded())
        guard let images, images.wallpaper(item).theme?.colors.isEmpty == false else { return }
        if item != tuneItem { tune = images.wallpaper(item).look }
        tuneItem = item
        tune.strength = min(1, max(0, tune.strength - Float(items) * 0.08))
        let wallpaper = images.wallpaper(item)
        Edits.keep(wallpaper.url, wallpaper.theme, tune)
        self.images!.items[images.index(item)].look = tune
        redraw()
    }

    private func pointer(_ pointer: PointerPhase, at point: CGPoint) {
        guard phase == .browsing else { return }
        if pointer == .moved {
            dock?.hover(point)
            return
        }
        if let studio = openStudio {
            switch pointer {
            case .down: studio.pointerDown(point)
            case .dragged: studio.pointerDragged(point)
            case .up: studio.pointerUp()
            case .secondary, .moved: break
            }
            redraw()
        } else if pointer == .secondary {
            if let item = scene?.item(at: point) {
                if item != Int(scroll.target.rounded()) {
                    move(to: item)
                    closeDetails()
                }
                toggleDetails()
            }
        } else if pointer == .down, detailsOpen.target > 0, let hit = details?.hit(point) {
            // A click elsewhere only puts the details away. It never applies.
            if let action = hit.action { perform(action) } else if !hit.inside { closeDetails() }
        } else if pointer == .down, let hit = dock?.hit(point), hit.inside {
            // Nothing on the dock may fall through to the wallpaper behind it.
            if let action = hit.action { perform(action) }
        } else if !dragHub(pointer, at: point), pointer == .down {
            click(point)
        }
    }

    /// The fan's badge is the handle that moves it. True if the event was used.
    private func dragHub(_ pointer: PointerPhase, at point: CGPoint) -> Bool {
        guard !inThemes, Settings.style == .fan, let size = view?.bounds.size else { return false }
        switch pointer {
        case .down:
            let badge = FanHub(point: hub, facing: facing.value)
                .badgeCenter(in: size, diameter: HubBlob.diameter)
            guard hypot(point.x - badge.x, point.y - badge.y) <= HubBlob.diameter / 2 else { return false }
            hubDrag = (point, hub)
        case .dragged:
            guard let drag = hubDrag else { return false }
            hub = FanHub.snapped(CGPoint(x: drag.hub.x + point.x - drag.pointer.x,
                                         y: drag.hub.y + point.y - drag.pointer.y), in: size)
            // Turn the short way round.
            let turn = FanHub.facing(at: hub, in: size) - facing.value
            facing.target = facing.value + atan2(sin(turn), cos(turn))
            spread.target = FanHub(point: hub, facing: facing.target).idealSpread(in: size)
            redraw()
        case .up:
            guard hubDrag != nil else { return false }
            hubDrag = nil
            Settings.fanHub = CGPoint(x: hub.x / size.width, y: hub.y / size.height)
        case .secondary, .moved:
            return false
        }
        return true
    }

    // MARK: - Studio

    /// The studio, unless it's on its way out.
    private var openStudio: Studio? { studio.flatMap { $0.progress.target > 0 ? $0 : nil } }

    private func enterStudio() {
        guard let images, let view else { return }
        snapTimer?.invalidate()
        scroll.target = scroll.target.rounded()
        let item = Int(scroll.target)
        let wallpaper = images.wallpaper(item), url = wallpaper.url
        let studio = Studio(theme: wallpaper.theme, look: inThemes && item == tuneItem ? tune : wallpaper.look,
                            remembered: { Edits.remembered(url, $0) }, keep: { Edits.keep(url, $0, $1) })
        studioChrome.subviews.forEach { $0.removeFromSuperview() } // one still sliding out
        studio.view.frame = view.bounds
        studioChrome.addSubview(studio.view)
        self.studio = studio
        redraw()
    }

    private func leaveStudio() {
        guard let studio, let images else { return }
        studio.dismiss()
        // Keep what was done, and show it on the blade or card with that palette.
        let url = images.wallpaper(Int(scroll.target.rounded())).url
        Edits.keep(url, studio.theme, studio.look)
        for index in self.images!.items.indices where self.images!.items[index].url == url
            && self.images!.items[index].theme == studio.theme {
            self.images!.items[index].look = studio.look
            self.images!.items[index].wasAdjusted = false
        }
        // Land on the scheme that was on show, if the pinwheel has it.
        if let theme = studio.theme, let index = images.items.firstIndex(where: { $0.theme == theme }),
           index != images.index(Int(scroll.target)) {
            scroll = Spring(Double(index), omega: 16)
        }
        tuneItem = -1
        wantedKey = []
        redraw()
    }

    private func scrub(_ items: Double) {
        guard phase == .browsing else { return }
        if clamps, let renderer = scene as? CardRenderer, let context = cardContext() {
            // Whole rows at a time.
            scrolled += items
            let rows = Int(scrolled / 1)
            guard rows != 0 else { return }
            scrolled -= Double(rows)
            return step(rows * renderer.layout.stride(context))
        }
        scroll.target += items
        snapTimer?.invalidate()
        let timer = Timer(timeInterval: 0.14, repeats: false) { [weak self] _ in
            guard let self, self.phase == .browsing else { return }
            self.scroll.target = self.scroll.target.rounded()
            self.redraw()
        }
        RunLoop.main.add(timer, forMode: .common)
        snapTimer = timer
        redraw()
    }

    private func click(_ point: CGPoint) {
        guard phase == .browsing, let item = scene?.item(at: point) else { return }
        if item == Int(scroll.target.rounded()) {
            apply()
        } else {
            snapTimer?.invalidate()
            move(to: item)
            redraw()
        }
    }

    // MARK: - Themes

    /// Choosing the wallpaper that's already up opens a pinwheel of themed
    /// versions of it, focused on the one in use. Dark ones first, then light.
    private func enterThemes() {
        guard let active else { return }
        var themes: [Theme?] = [nil] + Theme.dark + Theme.light
        // A scheme applied from the studio gets a blade of its own.
        if let theme = active.theme, !themes.contains(theme) { themes.append(theme) }
        let variants = themes.map { theme in
            theme == active.theme ? active
                : Wallpaper(url: active.url, theme: theme, look: Edits.look(active.url, theme))
        }
        inThemes = true
        show(variants, focus: variants.firstIndex { $0.theme == active.theme } ?? 0)
    }

    private func leaveThemes() {
        inThemes = false
        show(library, focus: active.flatMap { active in library.firstIndex { $0.url == active.url } } ?? 0)
    }

    private func show(_ items: [Wallpaper], focus: Int) {
        guard images != nil else { return }
        snapTimer?.invalidate()
        detailsOpen = Spring(0, omega: 15)
        images!.items = items
        tuneItem = -1
        tune = .neutral
        scroll = Spring(Double(focus), omega: 16)
        let visible = inThemes ? [Wallpaper(url: items[0].url)] : wanted(at: focus)
        cache.loadThumbsNow(visible)
        wantedKey = []
        updateWanted()
        openness = Spring(0, omega: inThemes ? 9 : 13)
        openness.target = 1
        // Cards don't cover the screen, so nothing can stay under them.
        installScene(keepingPrevious: inThemes || Settings.style == .fan)
        redraw()
    }

    // MARK: - Apply

    private func apply() {
        guard let images else { return }
        snapTimer?.invalidate()
        scroll.target = scroll.target.rounded()
        var chosen = images.wallpaper(Int(scroll.target))
        if let studio = openStudio {
            chosen.theme = studio.theme
            chosen.look = studio.look
            chosen.wasAdjusted = false
        } else if inThemes, Int(scroll.target) == tuneItem {
            chosen.look = tune
        }
        guard FileManager.default.fileExists(atPath: chosen.url.path) else {
            NSSound.beep()
            close()
            return
        }
        if let active, chosen.url == active.url, chosen.theme == active.theme,
           chosen.look == active.look, openStudio == nil, !(inThemes && active.wasAdjusted) {
            // Already on the desktop.
            if inThemes { close() } else { enterThemes() }
            return
        }
        Edits.choose(chosen.url, chosen.theme, chosen.look)
        // The fan has its own way out: it turns, with the new picture behind it.
        let fan = !inThemes && Settings.style == .fan
        let style = fan || UI.reducesMotion ? .open : Settings.transition.resolved
        if style != .open, let screen = panel?.screen ?? NSScreen.main, WallpaperTransition.canStart(on: screen) {
            // The picker, studio and all, stays put until the change can start.
            phase = .handoff
            // The controls go at once, so the key press shows.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                chrome?.animator().alphaValue = 0
            }
            let panel = self.panel
            WallpaperTransition.begin(style, to: chosen, decoded: decoded(chosen)) { [weak self] in
                if self?.panel === panel { self?.close() }
            }
            return
        }
        phase = .expanding
        applyStarted = CACurrentMediaTime()
        if !fan { expand.target = 1 }
        detailsOpen.target = 0
        if let studio = openStudio {
            expand = Spring(1, omega: 18) // already fills the screen
            studio.dismiss()
        }
        prepare(chosen)
        redraw()
    }

    /// Themed versions have to be written out before macOS can show them.
    private func prepare(_ chosen: Wallpaper) {
        guard chosen.isRecolored else {
            prepared = chosen.url
            return
        }
        prepared = nil
        let (width, height) = ThemedWallpapers.displayPixels
        let source = decoded(chosen)
        let panel = self.panel
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let file = ThemedWallpapers.create(chosen.url, theme: chosen.theme, look: chosen.look,
                                               width: width, height: height, decoded: source)
            DispatchQueue.main.async {
                guard let self, self.panel === panel, self.phase == .expanding else { return }
                if let file {
                    self.prepared = file
                    self.redraw()
                } else {
                    NSSound.beep()
                    self.close()
                }
            }
        }
    }

    /// The untouched picture at display size, if the picker is holding it.
    private func decoded(_ chosen: Wallpaper) -> CGImage? {
        guard chosen.isRecolored, let images else { return nil }
        let size = ThemedWallpapers.displayPixels
        guard size.width == images.pixelWidth, size.height == images.pixelHeight else { return nil }
        return cache.screenImage(Wallpaper(url: chosen.url), width: size.width, height: size.height)?.image
    }

    /// The picker covers the screen by now, so the swap happens out of sight,
    /// and then it opens up from the middle to show the desktop.
    private func commit(_ url: URL) {
        phase = .exiting
        prepared = nil
        CrossfadeWindow.cover(with: url)
        WallpaperApplier.apply(url)
        guard let view, let panel else { return tearDown() }
        panel.ignoresMouseEvents = true // the desktop is already showing through
        // Glass has faded out by now, and the reveal only masks the picture.
        if inThemes || Settings.style != .fan { chrome?.isHidden = true }
        if !inThemes && Settings.style == .fan {
            // Long enough for the cover to be on screen before anything is uncovered.
            spinStarted = CACurrentMediaTime() + 0.08
            redraw()
            return
        }
        PickerExit.run(on: view.layer!) { [weak self] in
            guard let self, self.panel === panel, self.phase == .exiting else { return }
            self.tearDown()
        }
    }

    // MARK: - Frames

    private func redraw() {
        needsRender = true
        link?.isPaused = false
    }

    /// The wallpapers the current layout would show with the focus on `item`.
    private func wanted(at item: Int) -> [Wallpaper] {
        guard let images else { return [] }
        let size = view?.bounds.size ?? NSScreen.main?.frame.size ?? .zero
        let items: [Int]
        if let cards = Settings.style.cardLayout {
            items = cards.wanted(at: item, count: images.items.count, size: size)
        } else {
            items = Array(item - FanLayout.reach...item + FanLayout.reach)
        }
        return items.map(images.wallpaper)
    }

    private func updateWanted() {
        guard let images else { return }
        let here = Int(scroll.value.rounded()), there = Int(scroll.target.rounded())
        // Away from the edges the wedges are wide enough to want sharper pictures.
        let wide = !inThemes && Settings.style == .fan && spread.target > 1.05
        let key = [here, there, wide ? 1 : 0]
        guard wantedKey != key else { return }
        wantedKey = key
        if inThemes {
            // The pinwheel only needs the untouched image.
            let original = [Wallpaper(url: images.wallpaper(0).url)]
            cache.want(thumbs: original, screens: original, width: images.pixelWidth, height: images.pixelHeight)
            return
        }
        var thumbs = wanted(at: here)
        if here != there { thumbs += wanted(at: there) }
        if Settings.style != .fan {
            // Cards are small; the screen image is only for the one that can be applied.
            let near = [there, there + 1, there - 1, there + 2, there - 2, here].map(images.wallpaper)
            cache.want(thumbs: thumbs, screens: [images.wallpaper(there)],
                       width: images.pixelWidth, height: images.pixelHeight,
                       cards: near, cardWidth: images.halfSize.width, cardHeight: images.halfSize.height)
            return
        }
        let screens = [there, there + 1, there - 1].map(images.wallpaper)
        // The focus and its neighbors too, so none goes soft while its full image loads.
        let near = wide ? (-4...4).map { images.wallpaper(there + $0) } : []
        cache.want(thumbs: thumbs, screens: screens, width: images.pixelWidth, height: images.pixelHeight,
                   mids: near, midWidth: images.halfSize.width, midHeight: images.halfSize.height)
    }

    /// A random pick may not have its full image yet. The pinwheel and studio
    /// draw their own, so there's nothing to wait for there.
    private func isSharp(_ images: PickerImages, waitedSince start: CFTimeInterval) -> Bool {
        inThemes || images.screenImage(Int(scroll.target.rounded())) != nil || CACurrentMediaTime() - start > 1
    }

    /// Eases the controls toward the colors of the focused picture.
    private func updatePalette(_ images: PickerImages, dt: Double) {
        let wallpaper = images.wallpaper(Int(scroll.target.rounded()))
        let key = "\(wallpaper.theme?.id ?? "")|\(wallpaper.url.path)"
        var goal = palettes[key]
        if goal == nil, let thumb = images.cache.thumb(wallpaper) {
            goal = UIPalette.of(thumb)
            palettes[key] = goal
        }
        guard let goal, goal != palette else { return }
        palette = palette.mixed(goal, Float(min(1, dt * 12)))
        needsRender = true
    }

    /// The dock, the details and the blur behind the cards. Returns true while
    /// the dock is still animating.
    private func updateChrome(_ state: PickerState) -> Bool {
        let fan = Settings.style == .fan
        let shown = max(0, min(1, state.open)) * max(0, min(1, 1 - state.expand)) * max(0, 1 - 3 * state.spin)
        if let backdrop {
            let alpha = !fan && !inThemes && Settings.blursBackdrop && studio == nil ? shown : 0
            backdrop.alphaValue = alpha
            backdrop.isHidden = alpha < 0.005
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let details, let shownDetails {
            details.show(shownDetails.facts, favorite: favorites.contains(shownDetails.url.path),
                         palette: state.palette, in: state.size,
                         amount: CGFloat(detailsOpen.value) * CGFloat(shown), scale: state.scale)
            if detailsOpen.value == 0 && detailsOpen.target == 0 {
                details.hide()
                self.shownDetails = nil
            }
        }
        guard let dock else { return false }
        dock.opacity = studio != nil ? 0 : shown

        // The fan's arrows depend on which way it faces.
        let sideways = abs(sin(facing.target)) > 0.7
        let arrows: String
        switch Settings.style {
        case .fan: arrows = sideways ? "← →" : "↑ ↓"
        case .collection: arrows = "↑ ↓"
        case .wall: arrows = "← → ↑ ↓"
        default: arrows = "← →"
        }
        let hint: String
        if inThemes {
            hint = "← → ↑ ↓  turn      ⏎  apply      ⌥-scroll  strength      E  studio      esc  back"
        } else if fan {
            hint = "\(arrows) or scroll  browse      ⏎  apply      right-click  details      drag the number  move the fan      esc  close"
        } else {
            hint = "\(arrows) or scroll  browse      ⏎ or click  apply      right-click  details      esc  close"
        }
        let path = focused?.url.path
        let content = Dock.Content(
            style: inThemes ? nil : Settings.style, filter: filter, colors: shownColors,
            starred: path.map(favorites.contains) ?? false,
            hasFavorites: all.contains { favorites.contains($0.url.path) },
            sort: Settings.sortOrder, transition: Settings.transition,
            backdrop: Settings.blursBackdrop, hint: hint)

        var top = state.size.height - topInset - 8
        if inThemes {
            top = 16 + Dock.height(content)
        } else if fan {
            // Out of the way of the fan's hub.
            let hub = state.fan.badgeCenter(in: state.size, diameter: HubBlob.diameter)
            let reach = HubBlob.diameter / 2 + 10
            if dock.frame(content, size: state.size, top: top).insetBy(dx: -reach, dy: -reach).contains(hub) {
                top = 16 + Dock.height(content)
            }
        }
        return dock.update(content, palette: state.palette, size: state.size, top: top, dt: state.dt, scale: state.scale)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let view, let scene, let images, let panel else { return }
        let interval = lastTimestamp.map { link.timestamp - $0 }
        lastTimestamp = link.timestamp
        if let interval, FrameStats.enabled { stats.record(interval: interval, refresh: link.duration) }
        // Cap the step so a stall doesn't jump the animation.
        let dt = min(interval ?? link.duration, 1.0 / 30)

        needsRender = false
        // The last sliver of the grow is invisible; don't wait for it.
        if phase == .expanding, expand.value > 0.997 { expand = Spring(1, omega: 18) }
        scroll.step(dt)
        // Each blade starts from the adjustments it was left with.
        if inThemes, Int(scroll.target.rounded()) != tuneItem {
            tuneItem = Int(scroll.target.rounded())
            tune = images.wallpaper(tuneItem).look
        }
        studio?.update(dt, size: view.bounds.size, scale: panel.backingScaleFactor, palette: palette)
        openness.step(dt)
        expand.step(dt)
        facing.step(dt)
        spread.step(dt)
        if let shownDetails, focused?.url != shownDetails.url { detailsOpen.target = 0 }
        detailsOpen.step(dt)
        updatePalette(images, dt: dt)
        updateWanted()

        // How far the fan has turned, or with Reduce Motion, faded.
        let still = UI.reducesMotion
        var spin = 0.0
        if let spinStarted {
            let t = max(0, min(1, (CACurrentMediaTime() - spinStarted) / (still ? 0.25 : 0.75)))
            spin = t * t * (3 - 2 * t)
            if still {
                view.layer!.opacity = Float(1 - spin)
                chrome?.alphaValue = 1 - spin
            }
        }

        var state = PickerState(scroll: scroll.value, open: openness.value, expand: expand.value,
                                isClosing: phase == .closing, size: view.bounds.size,
                                scale: panel.backingScaleFactor,
                                fan: FanHub(point: hub, facing: facing.value, spread: spread.value))
        if let studio {
            // Leaving drops the adjustments at once; applying keeps them to the end.
            if studio.progress.target > 0 || phase == .expanding || phase == .exiting { state.grade = studio.grade }
            state.studio = studio.progress.value
            state.split = studio.split
        } else if inThemes, tune != .neutral {
            state.grade = Grade(theme: images.wallpaper(tuneItem).theme, look: tune)
        }
        state.favorites = favorites
        state.target = Int(scroll.target.rounded())
        state.velocity = scroll.velocity
        state.dt = dt
        state.still = still
        state.palette = palette
        state.spin = still ? 0 : spin
        let dockMoving = updateChrome(state)
        let again = scene.render(state, images: images)
        if openness.isSettled { dropOutgoing() }

        if let openedAt {
            FrameStats.log(String(format: "first frame after %.0fms", (CACurrentMediaTime() - openedAt) * 1000))
            self.openedAt = nil
        }

        // The studio goes away once it has slid out, unless it's mid-apply.
        if phase == .browsing, let gone = studio, gone.progress.target == 0, gone.progress.isSettled {
            gone.view.removeFromSuperview()
            studio = nil
            redraw()
        }

        let studioSettled = studio?.isSettled ?? true
        if let spinStarted, CACurrentMediaTime() - spinStarted > (still ? 0.25 : 0.75) {
            tearDown()
        } else if spinStarted != nil {
            return // keeps running until the fan is gone
        } else if phase == .closing && openness.value < 0.004 {
            tearDown()
        } else if phase == .expanding, expand.isSettled, studioSettled, !again, let prepared,
                  expand.target == 0 || isSharp(images, waitedSince: applyStarted) {
            commit(prepared)
        } else if scroll.isSettled && openness.isSettled && expand.isSettled && facing.isSettled && spread.isSettled && detailsOpen.isSettled && !dockMoving && studioSettled && !again && !needsRender {
            link.isPaused = true // a still picker costs nothing
            lastTimestamp = nil
        }
    }
}
