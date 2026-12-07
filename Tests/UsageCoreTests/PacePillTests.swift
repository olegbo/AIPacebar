import XCTest
@testable import UsageCore

final class PacePillTests: XCTestCase {
    private let reset = Date(timeIntervalSince1970: 1_800_000_000)

    func testApprovedExample() throws {
        let pace = try XCTUnwrap(PacePill(usedPercent: 100 * 5.5 / 7, resetsAt: reset,
                                          now: reset.addingTimeInterval(-86_400)))
        XCTAssertEqual(pace.label, "5.5 vs 6/7")
        XCTAssertEqual(pace.used, 5.5 / 7, accuracy: 0.000001)
        XCTAssertEqual(pace.elapsed, 6.0 / 7, accuracy: 0.000001)
    }

    func testElapsedTimeUsesEachProvidersReset() throws {
        let now = reset.addingTimeInterval(-86_400)
        let first = try XCTUnwrap(PacePill(usedPercent: 20, resetsAt: reset, now: now))
        let second = try XCTUnwrap(PacePill(usedPercent: 20, resetsAt: reset.addingTimeInterval(43_200), now: now))
        XCTAssertEqual(first.label, "1.4 vs 6/7")
        XCTAssertEqual(second.label, "1.4 vs 5.5/7")
    }

    func testWindowBoundariesAndInvalidUsage() throws {
        let before = reset.addingTimeInterval(-2 * PacePill.duration)
        let pace = try XCTUnwrap(PacePill(usedPercent: 130, resetsAt: reset, now: before))
        XCTAssertEqual(pace.label, "7 vs 0/7")
        XCTAssertEqual(PacePill(usedPercent: -10, resetsAt: reset, now: before)?.used, 0)
        XCTAssertNil(PacePill(usedPercent: .nan, resetsAt: reset, now: before))
        XCTAssertNil(PacePill(usedPercent: 41, resetsAt: reset, now: reset))
    }

    func testPaceDescriptionUsesAnInclusiveFivePointBand() {
        XCTAssertEqual(PacePill(used: 0.4499, elapsed: 0.50)?.status, .underPace)
        XCTAssertEqual(PacePill(used: 0.45, elapsed: 0.50)?.status, .onPace)
        XCTAssertEqual(PacePill(used: 0.50, elapsed: 0.50)?.status, .onPace)
        XCTAssertEqual(PacePill(used: 0.55, elapsed: 0.50)?.status, .onPace)
        XCTAssertEqual(PacePill(used: 0.5501, elapsed: 0.50)?.status, .overPace)
        XCTAssertEqual(PacePill(used: 0.15, elapsed: 0.10)?.status, .onPace)
    }
}
