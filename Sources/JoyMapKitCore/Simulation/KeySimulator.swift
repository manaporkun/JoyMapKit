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

    public func pressKey(code: UInt16, flags: CGEventFlags = []) throws {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(code), keyDown: true) else {
            throw SimulationError.eventCreationFailed
        }
        if !flags.isEmpty {
            event.flags = flags
        }
        event.post(tap: .cghidEventTap)
    }

    public func releaseKey(code: UInt16, flags: CGEventFlags = []) throws {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: CGKeyCode(code), keyDown: false) else {
            throw SimulationError.eventCreationFailed
        }
        if !flags.isEmpty {
            event.flags = flags
        }
        event.post(tap: .cghidEventTap)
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
    private let cursorLocation: () -> CGPoint?
    private let displayBounds: () -> [CGRect]

    /// The exact position of the last simulated move, kept so sub-pixel stick movement
    /// accumulates. It is only reused while the real cursor is still there.
    private var lastPostedPosition: CGPoint?

    /// A real cursor this far or more from `lastPostedPosition` was moved by something else.
    static let resyncDistance: CGFloat = 1.0

    public convenience init() {
        self.init(cursorLocation: MouseSimulator.systemCursorLocation,
                  displayBounds: MouseSimulator.activeDisplayBounds)
    }

    /// `cursorLocation` and `displayBounds` use global display coordinates (origin at the
    /// top left of the main display, y down), as CGEvent does.
    init(cursorLocation: @escaping () -> CGPoint?, displayBounds: @escaping () -> [CGRect]) {
        eventSource = CGEventSource(stateID: .hidSystemState)
        self.cursorLocation = cursorLocation
        self.displayBounds = displayBounds
    }

    static func systemCursorLocation() -> CGPoint? {
        CGEvent(source: nil)?.location
    }

    static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return displays.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    /// The nearest point to `point` that lies on one of `displays`. Returns `point` unchanged
    /// when there are no displays.
    static func clamp(_ point: CGPoint, to displays: [CGRect]) -> CGPoint {
        var best: CGPoint?
        var bestDistance = CGFloat.infinity
        for rect in displays where !rect.isEmpty {
            // The last pixel row and column are at maxX - 1 and maxY - 1.
            let candidate = CGPoint(
                x: min(max(point.x, rect.minX), rect.maxX - 1),
                y: min(max(point.y, rect.minY), rect.maxY - 1)
            )
            let distance = hypot(candidate.x - point.x, candidate.y - point.y)
            if distance < bestDistance {
                best = candidate
                bestDistance = distance
                if distance == 0 { break }
            }
        }
        return best ?? point
    }

    /// Where a move by (dx, dy) should put the cursor: from the real cursor (or the exact last
    /// simulated position while the cursor is still there) and kept on screen.
    func nextPosition(dx: Double, dy: Double) -> CGPoint {
        let real = cursorLocation()
        let start: CGPoint
        if let last = lastPostedPosition,
           real.map({ hypot($0.x - last.x, $0.y - last.y) < Self.resyncDistance }) ?? true {
            start = last
        } else {
            start = real ?? lastPostedPosition ?? .zero
        }
        let target = CGPoint(x: start.x + dx, y: start.y + dy)
        let position = Self.clamp(target, to: displayBounds())
        lastPostedPosition = position
        return position
    }

    /// Clicks go where the cursor really is.
    func clickPosition() -> CGPoint {
        cursorLocation() ?? lastPostedPosition ?? .zero
    }

    public func moveMouse(dx: Double, dy: Double) throws {
        let newPos = nextPosition(dx: dx, dy: dy)

        guard let event = CGEvent(
            mouseEventSource: eventSource,
            mouseType: .mouseMoved,
            mouseCursorPosition: newPos,
            mouseButton: .left
        ) else {
            throw SimulationError.eventCreationFailed
        }
        event.post(tap: .cghidEventTap)
    }

    public func click(button: ActionConfig.MouseClickAction.MouseButton, down: Bool) throws {
        let pos = clickPosition()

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
