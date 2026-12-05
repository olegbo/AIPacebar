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

    static func render(_ row: Row, scale: CGFloat) -> NSImage? {
        let face = PacePillView(brand: row.brand, pace: row.pace, height: 18, stale: row.stale, highContrastBands: true)
            .frame(width: 99)
        let renderer = ImageRenderer(content: face)
        renderer.scale = scale
        let image = renderer.nsImage
        image?.isTemplate = false
        return image
    }
}
