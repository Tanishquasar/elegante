import AppKit

enum Glass {
    /// False before macOS 26, or with ELEGANTE_FROST set, to check the fallback.
    static let isLiquid: Bool = {
        guard ProcessInfo.processInfo.environment["ELEGANTE_FROST"] == nil else { return false }
        if #available(macOS 26.0, *) { return true }
        return false
    }()
}

/// A piece of Liquid Glass with something drawn on it. Before macOS 26 it's
/// frost: a rounded blur.
final class GlassPane: NSView {
    /// Draw here, in the pane's own coordinates.
    let content = NSView()
    private var backing: NSView!

    var radius: CGFloat = 0 {
        didSet {
            guard radius != oldValue else { return }
            if #available(macOS 26.0, *), let glass = backing as? NSGlassEffectView {
                glass.cornerRadius = radius
            } else {
                backing.layer?.cornerRadius = radius
            }
        }
    }

    /// Leans the glass toward a color, for legibility.
    var tint: CGColor? {
        didSet {
            guard tint != oldValue else { return }
            if #available(macOS 26.0, *), let glass = backing as? NSGlassEffectView {
                glass.tintColor = tint.flatMap { NSColor(cgColor: $0) }
            } else {
                content.layer?.backgroundColor = tint
                content.layer?.cornerRadius = radius
            }
        }
    }

    init(radius: CGFloat = 0) {
        super.init(frame: .zero)
        wantsLayer = true
        content.wantsLayer = true
        if #available(macOS 26.0, *), Glass.isLiquid {
            let glass = NSGlassEffectView()
            glass.contentView = content
            backing = glass
        } else {
            let frost = NSVisualEffectView()
            frost.material = .hudWindow
            frost.blendingMode = .withinWindow
            frost.state = .active
            frost.wantsLayer = true
            frost.layer?.masksToBounds = true
            frost.addSubview(content)
            backing = frost
        }
        addSubview(backing)
        defer { self.radius = radius }
    }

    required init?(coder: NSCoder) { nil }

    var canvas: CALayer { content.layer! }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        backing.frame = CGRect(origin: .zero, size: size)
        content.frame = CGRect(origin: .zero, size: size)
    }
}

/// Panes that flow into one another when they come within `spacing`.
final class GlassGroup: NSView {
    private let holder = NSView()

    init(spacing: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        holder.wantsLayer = true
        if #available(macOS 26.0, *), Glass.isLiquid {
            let container = NSGlassEffectContainerView()
            container.spacing = spacing
            container.contentView = holder
            addSubview(container)
        } else {
            addSubview(holder)
        }
    }

    required init?(coder: NSCoder) { nil }

    func add(_ pane: GlassPane) { holder.addSubview(pane) }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        for view in subviews + [holder] { view.frame = CGRect(origin: .zero, size: size) }
    }
}

/// Holds the glass over the picture. Clicks pass straight through to the view
/// underneath, which does its own hit testing.
final class ChromeView: NSView {
    override init(frame: NSRect = .zero) {
        super.init(frame: frame)
        // Glass lands half its own size away if anything above it lacks a layer.
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Light or dark glass, to suit the focused picture.
    func match(_ palette: UIPalette) {
        let name: NSAppearance.Name = palette.isDark ? .darkAqua : .aqua
        if appearance?.name != name { appearance = NSAppearance(named: name) }
    }
}
