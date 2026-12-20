import AppKit

enum PickerCommand {
    /// Up or down.
    case vertical(Int)
    /// Left or right.
    case horizontal(Int)
    case apply
    case switchStyle
    case character(Character)
    /// Space held or let go.
    case compare(Bool)
    case cancel
}

enum PointerPhase { case down, dragged, up, secondary, moved }

/// Turns input into commands and hosts the active layout's layer.
final class PickerView: NSView {
    var onCommand: ((PickerCommand) -> Void)?
    /// Movement in items, whether ⌥ was held when the gesture began, and where.
    var onScroll: ((Double, Bool, CGPoint) -> Void)?
    var onPointer: ((PointerPhase, CGPoint) -> Void)?
    private var optionScroll = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        // By character, as "/" sits on different keys across layouts. A held
        // key shouldn't flicker between styles.
        if event.charactersIgnoringModifiers == "/" || event.keyCode == 48 /* tab */ {
            if !event.isARepeat { onCommand?(.switchStyle) }
            return
        }
        switch event.keyCode {
        case 123: onCommand?(.horizontal(-1))  // left
        case 124: onCommand?(.horizontal(1))   // right
        case 126: onCommand?(.vertical(-1))    // up
        case 125: onCommand?(.vertical(1))     // down
        case 36, 76: onCommand?(.apply)        // return, enter
        case 53: onCommand?(.cancel)           // escape
        case 49: if !event.isARepeat { onCommand?(.compare(true)) } // space
        default:
            if let character = event.charactersIgnoringModifiers?.lowercased().first {
                onCommand?(.character(character))
            }
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { onCommand?(.compare(false)) }
    }

    override func cancelOperation(_ sender: Any?) { onCommand?(.cancel) }

    override func mouseDown(with event: NSEvent) { pointer(.down, event) }
    override func mouseDragged(with event: NSEvent) { pointer(.dragged, event) }
    override func mouseUp(with event: NSEvent) { pointer(.up, event) }
    override func mouseMoved(with event: NSEvent) { pointer(.moved, event) }
    override func rightMouseDown(with event: NSEvent) { pointer(.secondary, event) }

    private func pointer(_ phase: PointerPhase, _ event: NSEvent) {
        onPointer?(phase, convert(event.locationInWindow, from: nil))
    }

    /// Reports movement in items: trackpads move continuously, wheels by notches.
    override func scrollWheel(with event: NSEvent) {
        // Decided once per gesture, so letting go of ⌥ mid-glide changes nothing.
        if event.phase == .began || (event.phase == [] && event.momentumPhase == []) {
            optionScroll = event.modifierFlags.contains(.option)
        }
        let at = convert(event.locationInWindow, from: nil)
        let x = event.scrollingDeltaX, y = event.scrollingDeltaY
        let delta = abs(x) > abs(y) ? x : y
        guard delta != 0 else { return }
        if event.hasPreciseScrollingDeltas {
            onScroll?(Double(-delta) / 48, optionScroll, at)
        } else {
            onScroll?(delta > 0 ? -1 : 1, optionScroll, at)
        }
    }
}
