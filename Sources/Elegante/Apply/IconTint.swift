import AppKit

/// The tint of System Settings › Appearance › Icon & widget style. There is no
/// public API, so this uses the private SkyLight object that Settings does. On a
/// macOS where it's missing or has changed, nothing happens.
enum IconTint {
    /// SkyLight's tint name for a custom color ("Other").
    private static let custom: UInt32 = 10

    /// The color only shows in the Tinted styles; others are left alone.
    static var isInUse: Bool {
        UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme")?.hasPrefix("Tinted") == true
    }

    /// Tints to match the picture, in the background.
    static func match(_ wallpaper: URL) {
        guard Settings.tintsIcons, isInUse else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let color = autoreleasepool(invoking: { DominantColor.of(wallpaper) }) else { return }
            DispatchQueue.main.async { set(color) }
        }
    }

    private static func set(_ color: CGColor) {
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        typealias Fetch = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        typealias SetName = @convention(c) (AnyObject, Selector, UInt32) -> Void
        typealias GetColor = @convention(c) (AnyObject, Selector) -> Unmanaged<CGColor>?
        typealias SetColor = @convention(c) (AnyObject, Selector, Unmanaged<CGColor>) -> Void
        typealias Save = @convention(c) (AnyObject, Selector) -> Void

        let fetch = NSSelectorFromString("fetchCurrentIconAppearanceConfiguration")
        let setName = NSSelectorFromString("setIconTintColorName:")
        let getColor = NSSelectorFromString("otherIconTintColor")
        let setColor = NSSelectorFromString("setOtherIconTintColor:")
        let save = NSSelectorFromString("save")

        // The casts below are only safe while the signatures are what they were.
        func matches(_ method: Method?, _ encoding: String) -> Bool {
            method.flatMap(method_getTypeEncoding).map { String(cString: $0) } == encoding
        }

        guard let type: AnyClass = NSClassFromString("SLSIconAppearanceConfiguration"),
              let fetcher = class_getClassMethod(type, fetch), matches(fetcher, "@16@0:8"),
              [(setName, "v20@0:8I16"), (getColor, "^{CGColor=}16@0:8"),
               (setColor, "v24@0:8^{CGColor=}16"), (save, "v16@0:8")]
                  .allSatisfy({ matches(class_getInstanceMethod(type, $0.0), $0.1) }),
              let current = unsafeBitCast(method_getImplementation(fetcher), to: Fetch.self)(type, fetch)?
                  .takeUnretainedValue() as? NSObject
        else {
            NSLog("Elegante: this macOS doesn't let the icon tint be set")
            return
        }
        // Keep whatever strength the current custom color has.
        let strength = unsafeBitCast(current.method(for: getColor), to: GetColor.self)(current, getColor)?
            .takeUnretainedValue().alpha ?? 1
        guard let tint = color.copy(alpha: strength) else { return }
        withExtendedLifetime(tint) {
            unsafeBitCast(current.method(for: setName), to: SetName.self)(current, setName, custom)
            unsafeBitCast(current.method(for: setColor), to: SetColor.self)(current, setColor, .passUnretained(tint))
            unsafeBitCast(current.method(for: save), to: Save.self)(current, save)
        }
    }
}
