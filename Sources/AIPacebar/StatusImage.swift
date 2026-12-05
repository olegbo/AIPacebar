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
    }

    static func render(_ rows: [Row], scale: CGFloat) -> NSImage? {
        guard !rows.isEmpty else { return nil }
        let compact = rows.count > 1
        let height: CGFloat = compact ? 10 : 18
        let width: CGFloat = compact ? 73 : 99
        let face = VStack(spacing: 1) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                PacePillView(brand: row.brand, pace: row.pace, height: height, stale: row.stale)
                    .frame(width: width)
            }
        }
        let renderer = ImageRenderer(content: face)
        renderer.scale = scale
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}
