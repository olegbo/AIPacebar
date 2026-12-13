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
            return c.redComponent > 0.8 && c.greenComponent > 0.6
                && c.redComponent > c.greenComponent + 0.1 && c.blueComponent < 0.35
        }
        // The capsule begins at y = 5. Its usage pointer is already bright above that edge.
        XCTAssertTrue(try (124...130).contains { x in try (2...4).contains { try isAmber(x: x, y: $0) } })
        XCTAssertTrue(try (5...12).contains { x in try (15...21).contains { try isAmber(x: x, y: $0) } })
        XCTAssertFalse(try isAmber(x: 127, y: 18))
        XCTAssertFalse(try isAmber(x: 8, y: 2))
        for y in 7..<17 {
            for x in 22..<138 {
                XCTAssertFalse(try isAmber(x: x, y: y), "Amber at (\(x), \(y)) would enter the text area")
            }
        }
    }

    @MainActor
    func testPhoneWidgetQuotaStartsAtLeftCapAndReachesRightCapAtFullUsage() throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let now = reset.addingTimeInterval(-PacePill.duration / 2)
        for (used, percentages, fillsRight) in [(50.0, false, false), (99.4, false, true),
                                                (100.0, true, true)] {
            let pace = try XCTUnwrap(PacePill(usedPercent: used, resetsAt: reset, now: now))
            let view = PacePillView(brand: .claude, pace: pace, height: 19.5,
                                    highContrastBands: true, usesPercentages: percentages,
                                    marksInBorder: true, markerOutset: 4.5)
                .frame(width: 150)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))

            let left = try XCTUnwrap(bitmap.colorAt(x: 24, y: 17)?.usingColorSpace(.sRGB))
            let right = try XCTUnwrap(bitmap.colorAt(x: 276, y: 17)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(left.redComponent - left.blueComponent, 0.2, pace.label)
            XCTAssertEqual(right.redComponent - right.blueComponent > 0.2, fillsRight, pace.label)
            let elapsed = try XCTUnwrap(bitmap.colorAt(x: 270, y: 38)?.usingColorSpace(.sRGB))
            XCTAssertLessThan(elapsed.blueComponent, 0.4)
        }
    }

    @MainActor
    func testQuotaFillReachesBothCapsInEachPillLayout() throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let now = reset.addingTimeInterval(-PacePill.duration / 2)
        let empty = try XCTUnwrap(PacePill(usedPercent: 0, resetsAt: reset, now: now))
        let full = try XCTUnwrap(PacePill(usedPercent: 100, resetsAt: reset, now: now))

        func bitmap(_ image: NSImage?) throws -> NSBitmapImageRep {
            let tiff = try XCTUnwrap(image?.tiffRepresentation)
            return try XCTUnwrap(NSBitmapImageRep(data: tiff))
        }

        func checkEdges(_ before: NSBitmapImageRep, _ after: NSBitmapImageRep,
                        width: CGFloat, height: CGFloat, outset: CGFloat, layout: String) throws {
            // Sample several pixels in each cap so a letter crossing the band cannot hide the fill.
            let faceHeight = height - outset
            let inset = outset + max(3, faceHeight / 3)
            let top = Int((outset + faceHeight / 5) * 2)
            let bottom = Int((outset + faceHeight / 2 - 1) * 2)
            for x in [Int(inset * 2), Int((width - inset) * 2)] {
                var largestChange: CGFloat = 0
                for column in (x - 2)...(x + 2) {
                    for y in top...bottom {
                        let old = try XCTUnwrap(before.colorAt(x: column, y: y)?.usingColorSpace(.sRGB))
                        let new = try XCTUnwrap(after.colorAt(x: column, y: y)?.usingColorSpace(.sRGB))
                        largestChange = max(largestChange,
                                            abs(new.redComponent * new.alphaComponent - old.redComponent * old.alphaComponent),
                                            abs(new.greenComponent * new.alphaComponent - old.greenComponent * old.alphaComponent),
                                            abs(new.blueComponent * new.alphaComponent - old.blueComponent * old.alphaComponent))
                    }
                }
                XCTAssertGreaterThan(largestChange, 0.1, "\(layout) at x = \(x)")
            }
        }

        for (height, outset, width) in [(42.0, 5.5, 370.0), (38, 5.5, 150),
                                       (34, 4.5, 150), (29, 4.5, 150), (24, 4.5, 150),
                                       (16, 2.5, 72)] {
            for monochrome in [false, true] {
                func phonePill(_ pace: PacePill) throws -> NSBitmapImageRep {
                    let view = PacePillView(brand: .claude, pace: pace, height: height - outset,
                                            monochrome: monochrome, highContrastBands: true,
                                            marksInBorder: true, markerOutset: outset)
                        .frame(width: width)
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 2
                    return try bitmap(renderer.nsImage)
                }
                try checkEdges(phonePill(empty), phonePill(full), width: width, height: height,
                               outset: outset, layout: "iOS \(height) pt, monochrome: \(monochrome)")
            }
        }

        for count in [1, 2, 4] {
            func menuBar(_ pace: PacePill) throws -> NSBitmapImageRep {
                let rows = Array(repeating: StatusImage.Row(brand: .cursorModels, pace: pace,
                                                           stale: false, usesPercentages: true), count: count)
                return try bitmap(StatusImage.render(rows, scale: 2))
            }
            try checkEdges(menuBar(empty), menuBar(full), width: 99, height: count == 1 ? 18 : 10.5,
                           outset: PacePillView.usageMarkerOutset, layout: "macOS, \(count) rows")
        }
    }

    @MainActor
    func testBothMarkersRemainVisibleAtTheRightTip() throws {
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let pace = try XCTUnwrap(PacePill(usedPercent: 100, resetsAt: reset,
                                         now: reset.addingTimeInterval(-60)))
        for (width, height, outset) in [(99.0, 8.0, 2.5), (72, 13.5, 2.5), (150, 19.5, 4.5)] {
            let view = PacePillView(brand: .claude, pace: pace, height: height,
                                    highContrastBands: true, marksInBorder: true, markerOutset: outset)
                .frame(width: width)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.nsImage)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            let edge = Int((width - outset) * 2)
            let middle = Int((outset + height / 2) * 2)
            func containsMarker(in columns: Range<Int>) throws -> Bool {
                try columns.contains { x in
                    try (middle - 3...middle + 3).contains { y in
                        let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        return color.redComponent > 0.9 && color.greenComponent > 0.65 && color.blueComponent < 0.35
                    }
                }
            }
            XCTAssertTrue(try containsMarker(in: edge..<bitmap.pixelsWide), "Quota, width \(width)")
            XCTAssertTrue(try containsMarker(in: edge - 4..<edge), "Work time, width \(width)")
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
