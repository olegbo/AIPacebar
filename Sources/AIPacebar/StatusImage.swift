import AppKit
import SwiftUI
import UsageCore

/// Uses the same pill face as iPhone, sized to fit the macOS menu bar.
@MainActor
enum StatusImage {
    struct Row {
        let brand: PacePillView.Brand
        let pace: PacePill?
        let stale: Bool
        var usesPercentages = false
    }

    static func render(_ rows: [Row], scale: CGFloat) -> NSImage? {
        guard !rows.isEmpty else { return nil }
        // Keep the body and the pointer lane within a 22-point menu bar.
        let height: CGFloat = (rows.count == 1 ? 18 : 10.5) - PacePillView.usageMarkerOutset
        let columns = stride(from: 0, to: rows.count, by: 2).map { $0..<min($0 + 2, rows.count) }
        let face = HStack(alignment: .top, spacing: 2) {
            ForEach(columns, id: \.lowerBound) { column in
                VStack(spacing: 1) {
                    ForEach(column, id: \.self) { index in
                        let row = rows[index]
                        PacePillView(brand: row.brand, pace: row.pace, height: height, stale: row.stale,
                                     highContrastBands: true, usesPercentages: row.usesPercentages,
                                     colorByPace: true, marksInBorder: true)
                            .frame(width: 99)
                    }
                }
            }
        }
        let renderer = ImageRenderer(content: face)
        renderer.scale = scale
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}
