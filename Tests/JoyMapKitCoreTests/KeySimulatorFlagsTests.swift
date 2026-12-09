import XCTest
import CoreGraphics
@testable import JoyMapKitCore

/// Covers the flags KeySimulator puts on key events. Events are only built, never posted.
final class KeySimulatorFlagsTests: XCTestCase {
    private let modifierMask: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    private let arrows: [UInt16] = [123, 124, 125, 126]
    private let navigationAndFunctionKeys: [UInt16] = [115, 119, 116, 121, 96] // Home, End, Page Up, Page Down, F5
    private let plainKeys: [UInt16] = [0, 36, 49, 53] // A, Return, Space, Escape

    private func relevantBits(_ flags: CGEventFlags) -> CGEventFlags {
        flags.intersection(modifierMask.union(KeySimulator.keyImpliedFlagsMask))
    }

    func testArrowKeysImplyFnAndNumericPad() {
        for code in arrows {
            XCTAssertEqual(KeySimulator.impliedFlags(for: code), [.maskSecondaryFn, .maskNumericPad], "keyCode \(code)")
        }
    }

    func testNavigationAndFunctionKeysImplyFn() {
        for code in navigationAndFunctionKeys {
            XCTAssertEqual(KeySimulator.impliedFlags(for: code), .maskSecondaryFn, "keyCode \(code)")
        }
    }

    func testPlainKeysImplyNothing() {
        for code in plainKeys {
            XCTAssertEqual(KeySimulator.impliedFlags(for: code), [], "keyCode \(code)")
        }
    }

    func testModifiersOnArrowKeepFnAndNumericPad() {
        let flags = KeySimulator.eventFlags(for: 123, modifiers: [.maskControl, .maskAlternate, .maskCommand])
        XCTAssertEqual(flags, [.maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn, .maskNumericPad])
    }

    func testBuiltEventCarriesExactlyRequestedAndImpliedFlags() throws {
        let simulator = KeySimulator()
        for keyDown in [true, false] {
            let arrow = try simulator.makeKeyEvent(code: 123, keyDown: keyDown, flags: [.maskCommand, .maskShift])
            XCTAssertEqual(relevantBits(arrow.flags), [.maskCommand, .maskShift, .maskSecondaryFn, .maskNumericPad])

            let plainArrow = try simulator.makeKeyEvent(code: 123, keyDown: keyDown, flags: [])
            XCTAssertEqual(relevantBits(plainArrow.flags), [.maskSecondaryFn, .maskNumericPad])

            let plainReturn = try simulator.makeKeyEvent(code: 36, keyDown: keyDown, flags: [])
            XCTAssertEqual(relevantBits(plainReturn.flags), [])
        }
    }
}
