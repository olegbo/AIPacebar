import XCTest
@testable import UsageCore

final class PacePillViewTests: XCTestCase {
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
