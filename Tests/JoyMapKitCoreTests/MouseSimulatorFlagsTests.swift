import XCTest
import CoreGraphics
@testable import JoyMapKitCore

/// Covers the flags MouseSimulator puts on mouse events. Events are only built, never posted.
final class MouseSimulatorFlagsTests: XCTestCase {
    private let modifierMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift, .maskSecondaryFn, .maskNumericPad]
    private let origin = CGPoint(x: 10, y: 10)

    private func relevantBits(_ flags: CGEventFlags) -> CGEventFlags { flags.intersection(modifierMask) }

    private func allEvents(_ simulator: MouseSimulator) throws -> [CGEvent] {
        var events: [CGEvent] = [
            try simulator.makeMoveEvent(to: origin),
            try simulator.makeScrollEvent(dx: 0, dy: 5),
        ]
        for button in [ActionConfig.MouseClickAction.MouseButton.left, .right, .middle] {
            for down in [true, false] {
                events.append(try simulator.makeClickEvent(button: button, down: down, at: origin))
            }
        }
        return events
    }

    func testMouseEventsCarryNoModifiersByDefault() throws {
        for event in try allEvents(MouseSimulator()) {
            XCTAssertEqual(relevantBits(event.flags), [], "event type \(event.type.rawValue)")
        }
    }

    func testMouseEventsCarryHeldModifiers() throws {
        let simulator = MouseSimulator()
        simulator.modifierFlags = [.maskCommand, .maskShift]
        for event in try allEvents(simulator) {
            XCTAssertEqual(relevantBits(event.flags), [.maskCommand, .maskShift], "event type \(event.type.rawValue)")
        }
    }

    func testDispatcherKeepsMouseModifiersInSyncWithHeldModifierButtons() throws {
        let mouse = MockMouseSimulator()
        let dispatcher = ActionDispatcher(keySimulator: MockKeySimulator(), mouseSimulator: mouse)
        let command = ActionConfig.keyPress(.init(keyCode: 55, key: "Command"))
        let hyperLeft = ActionConfig.keyPress(.init(keyCode: 123, modifiers: [.control, .option, .command]))

        try dispatcher.dispatch(hyperLeft, pressed: true)
        try dispatcher.dispatch(hyperLeft, pressed: false)
        XCTAssertEqual(mouse.modifierFlags, [], "a shortcut's own modifiers never reach mouse events")

        try dispatcher.dispatch(command, pressed: true)
        XCTAssertEqual(mouse.modifierFlags, .maskCommand, "a held Command button makes clicks Command-clicks")

        try dispatcher.dispatch(command, pressed: false)
        XCTAssertEqual(mouse.modifierFlags, [])
    }
}
