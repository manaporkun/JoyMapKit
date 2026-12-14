import XCTest
import CoreGraphics
@testable import JoyMapKitCore

/// Covers where MouseSimulator puts the cursor. Uses a fake cursor and displays; nothing is posted.
final class MouseSimulatorPositionTests: XCTestCase {
    private var cursor: CGPoint? = CGPoint(x: 500, y: 400)
    private var displays: [CGRect] = [CGRect(x: 0, y: 0, width: 1440, height: 900)]
    private var simulator: MouseSimulator!

    override func setUp() {
        super.setUp()
        simulator = MouseSimulator(
            cursorLocation: { [unowned self] in self.cursor },
            displayBounds: { [unowned self] in self.displays }
        )
    }

    /// Moves like a real cursor would: the system puts the cursor where the event said.
    @discardableResult
    private func move(_ dx: Double, _ dy: Double) -> CGPoint {
        let position = simulator.nextPosition(dx: dx, dy: dy)
        cursor = position
        return position
    }

    func testStaysOnScreenAndComesBackImmediately() {
        for _ in 0..<240 { move(25, 0) }  // two seconds of full right at 120 Hz
        XCTAssertEqual(cursor, CGPoint(x: 1439, y: 400), "stops at the last column")
        XCTAssertEqual(move(-25, 0), CGPoint(x: 1414, y: 400), "the first move back is visible")
    }

    func testClampsEveryEdge() {
        XCTAssertEqual(move(-10_000, -10_000), CGPoint(x: 0, y: 0))
        XCTAssertEqual(move(10_000, 10_000), CGPoint(x: 1439, y: 899))
    }

    func testSubPixelMovesAccumulate() {
        for _ in 0..<10 { move(0.25, 0) }
        XCTAssertEqual(cursor!.x, 502.5, accuracy: 0.0001)
    }

    func testFollowsTheRealCursorAfterTheTrackpadMovesIt() {
        move(10, 0)
        cursor = CGPoint(x: 100, y: 100)  // moved with the trackpad
        XCTAssertEqual(move(5, 5), CGPoint(x: 105, y: 105))
    }

    func testClicksUseTheRealCursor() {
        move(10, 0)
        cursor = CGPoint(x: 42, y: 24)
        XCTAssertEqual(simulator.clickPosition(), CGPoint(x: 42, y: 24))
    }

    func testCrossesIntoAnAdjacentDisplay() {
        displays.append(CGRect(x: 1440, y: 0, width: 1920, height: 1080))
        XCTAssertEqual(move(1000, 0), CGPoint(x: 1500, y: 400), "lands on the second display")
        XCTAssertEqual(move(0, 2000), CGPoint(x: 1500, y: 1079), "bottom of the taller display")
        XCTAssertEqual(move(-200, 0), CGPoint(x: 1440, y: 1079),
                       "below the shorter display, stops at the left edge, as a real mouse does")
        XCTAssertEqual(move(-200, -300), CGPoint(x: 1240, y: 779), "crosses back where the displays meet")
    }

    func testDisplayLeftOfOrAboveMainUsesNegativeCoordinates() {
        displays.append(CGRect(x: -1920, y: -200, width: 1920, height: 1080))
        XCTAssertEqual(move(-1000, -500), CGPoint(x: -500, y: -100))
        XCTAssertEqual(move(-5000, 0), CGPoint(x: -1920, y: -100))
    }

    func testWithoutCursorOrDisplaysStillMoves() {
        cursor = nil
        displays = []
        XCTAssertEqual(simulator.nextPosition(dx: 3, dy: 4), CGPoint(x: 3, y: 4))
        XCTAssertEqual(simulator.nextPosition(dx: 3, dy: 4), CGPoint(x: 6, y: 8))
    }

    func testRealSystemQueriesReturnSomething() {
        // Sanity check on the default providers; a CI runner may have no display.
        let bounds = MouseSimulator.activeDisplayBounds()
        if let location = MouseSimulator.systemCursorLocation(), !bounds.isEmpty {
            XCTAssertEqual(MouseSimulator.clamp(location, to: bounds).x, location.x, accuracy: 1)
        }
    }
}
