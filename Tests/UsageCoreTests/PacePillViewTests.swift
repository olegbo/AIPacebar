import XCTest
@testable import UsageCore

final class PacePillViewTests: XCTestCase {
    func testPaceTintInterpolatesFromYellowInBothDirections() {
        let yellow = PacePillView.paceTint(for: 0)
        let green = PacePillView.paceTint(for: -0.2)
        let red = PacePillView.paceTint(for: 0.2)
        XCTAssertGreaterThan(yellow.x, yellow.y)
        XCTAssertGreaterThan(yellow.y, yellow.z)
        XCTAssertGreaterThan(green.y, green.x)
        XCTAssertGreaterThan(red.x, red.y)
        XCTAssertEqual(PacePillView.paceTint(for: -0.10), (green + yellow) / 2)
        XCTAssertEqual(PacePillView.paceTint(for: 0.10), (red + yellow) / 2)
        XCTAssertEqual(PacePillView.paceTint(for: -0.30), green)
        XCTAssertEqual(PacePillView.paceTint(for: 0.30), red)
        XCTAssertNotEqual(PacePillView.paceTint(for: 0.02), PacePillView.paceTint(for: 0.03))
    }

    func testProviderLabels() {
        XCTAssertEqual(PacePillView.Brand.claude.label, "CL")
        XCTAssertEqual(PacePillView.Brand.codex.label, "CX")
    }

    func testTickIsCenteredOnTheValue() {
        XCTAssertEqual(PacePillView.tickOffset(centeredAt: 50, width: 4), 48)
    }

    func testTickAtTheStartStaysInsideThePill() {
        XCTAssertEqual(PacePillView.tickOffset(centeredAt: 1, width: 4), 0)
    }

    func testTickStaysVisibleOnSmallPills() {
        XCTAssertEqual(PacePillView.tickWidth(half: 4), 3)
        XCTAssertGreaterThan(PacePillView.tickWidth(half: 14.5), 5)
    }
}
