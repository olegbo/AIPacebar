import AppKit
import XCTest
@testable import AIPacebar

final class StatusImageTests: XCTestCase {
    @MainActor
    func testEnabledProvidersRenderAsTwoRowsEvenWithoutUsageData() throws {
        let image = try XCTUnwrap(StatusImage.render([
            .init(brand: .claude, pace: nil, stale: false),
            .init(brand: .codex, pace: nil, stale: false)
        ], scale: 2))
        XCTAssertEqual(image.size, NSSize(width: 99, height: 21))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let x = bitmap.pixelsWide / 2
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 4)).alphaComponent, 0)
        XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2)).alphaComponent, 0)
        XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh * 3 / 4)).alphaComponent, 0)
    }

    @MainActor
    func testSingleProviderRemainsFullHeight() throws {
        let image = try XCTUnwrap(StatusImage.render([
            .init(brand: .codex, pace: nil, stale: false)
        ], scale: 2))
        XCTAssertEqual(image.size, NSSize(width: 99, height: 18))
        XCTAssertNil(StatusImage.render([], scale: 2))
    }
}
