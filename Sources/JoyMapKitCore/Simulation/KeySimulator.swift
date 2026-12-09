import AppKit
import Foundation
import CoreGraphics

/// Protocol for keyboard event simulation, enabling testability.
public protocol KeySimulating {
    func pressKey(code: UInt16, flags: CGEventFlags) throws
    func releaseKey(code: UInt16, flags: CGEventFlags) throws
    func tapKey(code: UInt16, flags: CGEventFlags, holdMs: Int?) throws
    func modifierChanged(code: UInt16, flags: CGEventFlags) throws
}

/// Simulates keyboard events using CGEvent.
public final class KeySimulator: KeySimulating {
    private let eventSource: CGEventSource?

    public init() {
        eventSource = CGEventSource(stateID: .hidSystemState)
    }

    /// Flags macOS attaches to a key itself rather than to a held modifier:
    /// `fn` on arrow, navigation and function keys, plus `numericPad` on arrow keys.
    static let keyImpliedFlagsMask: CGEventFlags = [.maskSecondaryFn, .maskNumericPad]

    /// The flags macOS assigns to `code` when no modifiers are held.
    ///
    /// Read from a fresh private-state source, which has never posted an event and so
    /// carries no modifier state of its own.
    static func impliedFlags(for code: UInt16) -> CGEventFlags {
        let probeSource = CGEventSource(stateID: .privateState)
        guard let probe = CGEvent(keyboardEventSource: probeSource, virtualKey: CGKeyCode(code), keyDown: true) else {
            return []
        }
        return probe.flags.intersection(keyImpliedFlagsMask)
    }

    /// The complete flag set for a key event: the requested modifiers plus the key's own flags.
    static func eventFlags(for code: UInt16, modifiers: CGEventFlags) -> CGEventFlags {
        modifiers.union(impliedFlags(for: code))
    }

    /// Builds a key event with its flags set explicitly, even when `flags` is empty.
    ///
    /// Events created from the shared `hidSystemState` source otherwise pick up modifier
    /// state left by earlier events posted through it, so a plain key could go out with a
    /// previous shortcut's modifiers. Assigning only `flags` would instead drop the `fn` /
    /// `numericPad` bits a real keyboard sends with arrow keys, which apps matching the
    /// full flag set rely on.
    func makeKeyEvent(code: UInt16, keyDown: Bool, flags: CGEventFlags) throws -> CGEvent {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(code), keyDown: keyDown) else {
            throw SimulationError.eventCreationFailed
        }
        event.flags = Self.eventFlags(for: code, modifiers: flags)
        return event
    }

    public func pressKey(code: UInt16, flags: CGEventFlags = []) throws {
        try makeKeyEvent(code: code, keyDown: true, flags: flags).post(tap: .cghidEventTap)
    }

    public func releaseKey(code: UInt16, flags: CGEventFlags = []) throws {
        try makeKeyEvent(code: code, keyDown: false, flags: flags).post(tap: .cghidEventTap)
    }

    /// Posts a flags-changed event for a modifier key; `flags` is the full modifier state after the change.
    public func modifierChanged(code: UInt16, flags: CGEventFlags) throws {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(code), keyDown: !flags.isEmpty) else {
            throw SimulationError.eventCreationFailed
        }
        event.type = .flagsChanged
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    public func tapKey(code: UInt16, flags: CGEventFlags = [], holdMs: Int? = nil) throws {
        try pressKey(code: code, flags: flags)
        if let holdMs, holdMs > 0 {
            // Blocking call — only use from non-cooperative (thread-based) contexts.
            // MacroRunner handles delays externally via Task.sleep for async contexts.
            Thread.sleep(forTimeInterval: Double(holdMs) / 1000.0)
        }
        try releaseKey(code: code, flags: flags)
    }
}

/// Simulates mouse events using CGEvent.
public protocol MouseSimulating {
    func moveMouse(dx: Double, dy: Double) throws
    func click(button: ActionConfig.MouseClickAction.MouseButton, down: Bool) throws
    func scroll(dx: Double, dy: Double) throws
}

public final class MouseSimulator: MouseSimulating {
    private let eventSource: CGEventSource?
    private var lastKnownPosition: CGPoint?

    public init() {
        eventSource = CGEventSource(stateID: .hidSystemState)
    }

    private func getCurrentPosition() -> CGPoint {
        let nsPos = NSEvent.mouseLocation
        if let screen = NSScreen.main {
            return CGPoint(x: nsPos.x, y: screen.frame.height - nsPos.y)
        }
        return CGPoint(x: nsPos.x, y: nsPos.y)
    }

    public func moveMouse(dx: Double, dy: Double) throws {
        let currentPos = lastKnownPosition ?? getCurrentPosition()
        let newPos = CGPoint(x: currentPos.x + dx, y: currentPos.y + dy)

        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .mouseMoved,
            mouseCursorPosition: newPos,
            mouseButton: .left
        ) else {
            throw SimulationError.eventCreationFailed
        }
        event.post(tap: .cghidEventTap)
        lastKnownPosition = newPos
    }

    public func click(button: ActionConfig.MouseClickAction.MouseButton, down: Bool) throws {
        let pos = lastKnownPosition ?? getCurrentPosition()

        let (mouseType, mouseButton): (CGEventType, CGMouseButton) = switch button {
        case .left:   (down ? .leftMouseDown : .leftMouseUp, .left)
        case .right:  (down ? .rightMouseDown : .rightMouseUp, .right)
        case .middle: (down ? .otherMouseDown : .otherMouseUp, .center)
        }

        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: mouseType,
            mouseCursorPosition: pos,
            mouseButton: mouseButton
        ) else {
            throw SimulationError.eventCreationFailed
        }
        event.post(tap: .cghidEventTap)
    }

    public func scroll(dx: Double, dy: Double) throws {
        guard let event = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(dy),
            wheel2: Int32(dx),
            wheel3: 0
        ) else {
            throw SimulationError.eventCreationFailed
        }
        event.post(tap: .cghidEventTap)
    }
}

public enum SimulationError: Error, CustomStringConvertible {
    case eventCreationFailed
    case accessibilityNotGranted

    public var description: String {
        switch self {
        case .eventCreationFailed:
            return "Failed to create CGEvent"
        case .accessibilityNotGranted:
            return "Accessibility permission not granted. Go to System Settings > Privacy & Security > Accessibility"
        }
    }
}
