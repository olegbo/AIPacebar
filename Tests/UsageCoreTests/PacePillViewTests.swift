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

    func testContourFollowsTheCapsAndStraightEdgeAtMockupValues() {
        let samples: [(units: Double, degrees: Double)] = [
            (0, -90), (0.1, -76), (0.3, -47), (3.5, 0),
            (6.5, 19), (6.7, 47), (6.9, 76), (7, 90),
        ]
        var previousX = -1.0
        for sample in samples {
            let pose = PacePillView.contour(at: sample.units / 7, width: 341, height: 42)
            XCTAssertEqual(pose.angle * 180 / .pi, sample.degrees, accuracy: 0.5)
            XCTAssertGreaterThan(pose.point.x, previousX)
            previousX = pose.point.x
        }
        let left = PacePillView.contour(at: 0, width: 341, height: 42)
        let right = PacePillView.contour(at: 1, width: 341, height: 42)
        XCTAssertEqual(left.point, CGPoint(x: 0, y: 21))
        XCTAssertEqual(right.point.x, 341, accuracy: 0.000_001)
        XCTAssertEqual(right.point.y, 21, accuracy: 0.000_001)
    }

    func testMarkerAndFillUseTheRoundedMaximumFromTheLabel() {
        XCTAssertEqual(PacePill.displayedFraction(0.994, asPercent: false), 1)
        XCTAssertEqual(PacePill.displayedFraction(0.994, asPercent: true), 0.994)
        XCTAssertEqual(PacePill.displayedFraction(0.996, asPercent: true), 1)
    }
}
