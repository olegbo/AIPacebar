import AppKit
import SwiftUI
import UsageCore
import XCTest
@testable import AIPacebar

final class StatusImageTests: XCTestCase {
    @MainActor
    func testEnabledProvidersRenderAsTwoRowsEvenWithoutUsageData() throws {
        let image = try XCTUnwrap(StatusImage.render([
            .init(brand: .claude, pace: nil, stale: false),
            .init(brand: .codex, pace: nil, stale: false)
        ], scale: 2))
        XCTAssertEqual(image.size, NSSize(width: 99, height: 22))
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

    @MainActor
    func testFourProvidersFitInTwoColumns() throws {
        let rows: [StatusImage.Row] = [
            .init(brand: .claude, pace: nil, stale: false),
            .init(brand: .codex, pace: nil, stale: false),
            .init(brand: .cursorModels, pace: nil, stale: false, usesPercentages: true),
            .init(brand: .cursorOtherModels, pace: nil, stale: false, usesPercentages: true),
        ]
        for count in [3, 4] {
            let image = try XCTUnwrap(StatusImage.render(Array(rows.prefix(count)), scale: 2))
            XCTAssertEqual(image.size, NSSize(width: 200, height: 22))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            let rightColumn = bitmap.pixelsWide * 3 / 4
            XCTAssertGreaterThan(try XCTUnwrap(bitmap.colorAt(x: rightColumn, y: bitmap.pixelsHigh / 4)).alphaComponent, 0)
            let bottomRight = try XCTUnwrap(bitmap.colorAt(x: rightColumn, y: bitmap.pixelsHigh * 3 / 4)).alphaComponent
            if count == 4 { XCTAssertGreaterThan(bottomRight, 0) } else { XCTAssertEqual(bottomRight, 0) }
        }
    }

    @MainActor
    func testPaceTintsBothHalvesBeyondTheFilledBars() throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        for used: Double? in [32, 49, 68, nil] {
            let pace = used.flatMap { PacePill(usedPercent: $0, resetsAt: reset,
                                               now: reset.addingTimeInterval(-PacePill.duration / 2)) }
            let image = try XCTUnwrap(StatusImage.render([
                .init(brand: .cursorModels, pace: pace, stale: false, usesPercentages: true)
            ], scale: 2))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            let x = bitmap.pixelsWide * 4 / 5
            for y in [9, bitmap.pixelsHigh - 6] {
                let sample = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                switch used {
                case 32: XCTAssertGreaterThan(sample.greenComponent, sample.redComponent + 0.05)
                case 49:
                    XCTAssertGreaterThan(sample.redComponent, sample.blueComponent + 0.05)
                    XCTAssertGreaterThan(sample.greenComponent, sample.blueComponent + 0.05)
                case 68: XCTAssertGreaterThan(sample.redComponent, sample.greenComponent + 0.05)
                default:
                    XCTAssertEqual(sample.redComponent, sample.greenComponent, accuracy: 0.02)
                    XCTAssertEqual(sample.redComponent, sample.blueComponent, accuracy: 0.02)
                }
            }
        }
    }

    @MainActor
    func testUsagePointerStandsAboveTextEvenInCompactStack() throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let pace = try XCTUnwrap(PacePill(usedPercent: 100 * 4.5 / 7, resetsAt: reset,
                                         now: reset.addingTimeInterval(-PacePill.duration * (1 - 0.2 / 7))))
        let image = try XCTUnwrap(StatusImage.render([
            .init(brand: .claude, pace: pace, stale: false),
            .init(brand: .codex, pace: nil, stale: false),
        ], scale: 2))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        func isAmber(x: Int, y: Int) throws -> Bool {
            let c = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            return c.redComponent > 0.93 && c.greenComponent > 0.73 && c.greenComponent < 0.89 && c.blueComponent < 0.35
        }
        // The capsule begins at y = 5. Its usage pointer is already bright above that edge.
        for y in 2...4 { XCTAssertTrue(try isAmber(x: 123, y: y)) }
        for y in 17...20 { XCTAssertTrue(try isAmber(x: 29, y: y)) }
        XCTAssertFalse(try isAmber(x: 123, y: 18))
        XCTAssertFalse(try isAmber(x: 29, y: 2))
        for y in 7..<17 {
            for x in 22..<138 {
                XCTAssertFalse(try isAmber(x: x, y: y), "Amber at (\(x), \(y)) would enter the text area")
            }
        }
    }

    @MainActor
    func testPhoneWidgetPointersFitOriginalRowHeights() throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let pace = try XCTUnwrap(PacePill(usedPercent: 50, resetsAt: reset,
                                         now: reset.addingTimeInterval(-PacePill.duration / 2)))
        for (height, outset, monochrome) in [(29.0, 4.5, true), (38.0, 5.5, false)] {
            let view = PacePillView(brand: .claude, pace: pace, height: height - outset,
                                    monochrome: monochrome, highContrastBands: true,
                                    marksInBorder: true, markerOutset: outset)
                .frame(width: 150)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            XCTAssertEqual(image.size, NSSize(width: 150, height: height))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            let pixels = (130...170).compactMap { bitmap.colorAt(x: $0, y: 4)?.usingColorSpace(.sRGB) }
            XCTAssertTrue(pixels.contains { pixel in
                pixel.redComponent > 0.93 && (monochrome ? pixel.blueComponent > 0.93 : pixel.blueComponent < 0.35)
            }, "The usage pointer should render in the reserved lane above the capsule")
        }
    }
}
