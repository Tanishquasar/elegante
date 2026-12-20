import Carbon.HIToolbox

/// A system-wide hotkey through Carbon, which needs no Accessibility permission.
final class HotKey {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let action: () -> Void

    /// Returns nil if the combination can't be registered.
    init?(_ combo: HotKeyCombo, action: @escaping () -> Void) {
        self.action = action
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // A C function pointer can't capture, so `self` travels through userData.
        let handler: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            Unmanaged<HotKey>.fromOpaque(userData).takeUnretainedValue().action()
            return noErr
        }
        guard InstallEventHandler(GetApplicationEventTarget(), handler, 1, &spec,
                                  Unmanaged.passUnretained(self).toOpaque(), &handlerRef) == noErr else { return nil }
        let id = EventHotKeyID(signature: OSType(0x454C_4754), id: 1) // "ELGT"
        guard RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0,
                                  &hotKeyRef) == noErr else { return nil }
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
