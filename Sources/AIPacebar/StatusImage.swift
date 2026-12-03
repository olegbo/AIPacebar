import AppKit
import UsageCore

/// Draws the Zoom-like pill: provider badge on the left, then progress fill,
/// work-pace marker and "2/7" on top. Several providers share one pill as
/// horizontal rows, the first one on top.
enum StatusImage {
    struct Row {
        let title: String
        let badge: String
        let fill: Double
        let marker: Double?
        let color: NSColor

        /// Outdated numbers keep their fill but lose the pace colour, so they don't read as live.
        init(_ progress: WeekProgress, badge: String, stale: Bool = false) {
            title = Formatting.barTitle(usedDays: progress.usedDays)
            self.badge = badge
            fill = progress.utilization
            marker = progress.workFraction
            color = stale ? .systemGray : StatusImage.color(for: progress.status)
        }

        private init(title: String, badge: String) {
            self.title = title
            self.badge = badge
            fill = 0
            marker = nil
            color = .systemGray
        }

        static func placeholder(_ title: String, badge: String) -> Row {
            Row(title: title, badge: badge)
        }
    }

    private static let size = NSSize(width: 72, height: 18)
    private static let badgeWidth: CGFloat = 22
    private static let background = NSColor(white: 0.22, alpha: 0.9)
    private static let badgeBackground = NSColor(white: 0.1, alpha: 0.9)

    static func color(for status: WeekProgress.Status) -> NSColor {
        switch status {
        case .underPace: return .systemBlue
        case .slightlyOver: return .systemOrange
        case .overPace: return .systemRed
        }
    }

    static func render(_ rows: [Row]) -> NSImage {
        let image = NSImage(size: size, flipped: true) { rect in
            let pill = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
            background.setFill()
            pill.fill()

            NSGraphicsContext.saveGraphicsState()
            pill.addClip()
            badgeBackground.setFill()
            NSRect(x: 0, y: 0, width: badgeWidth, height: rect.height).fill()
            let rowHeight = rect.height / CGFloat(max(rows.count, 1))
            for (index, row) in rows.enumerated() {
                drawBars(row, in: track(rect, row: index, height: rowHeight))
            }
            // Thin separators between stacked rows.
            NSColor.black.withAlphaComponent(0.5).setFill()
            for index in rows.indices.dropFirst() {
                NSRect(x: 0, y: CGFloat(index) * rowHeight - 0.5, width: rect.width, height: 1).fill()
            }
            NSGraphicsContext.restoreGraphicsState()

            let stacked = rows.count > 1
            for (index, row) in rows.enumerated() {
                let rowRect = NSRect(x: 0, y: CGFloat(index) * rowHeight, width: rect.width, height: rowHeight)
                let badgeRect = NSRect(x: 1.5, y: rowRect.minY, width: badgeWidth, height: rowHeight)
                drawText(row.badge, in: badgeRect, size: stacked ? 6.5 : 8.5, alpha: 0.75)
                drawText(row.title, in: track(rect, row: index, height: rowHeight), size: stacked ? 8 : 11.5, alpha: 1)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func track(_ rect: NSRect, row: Int, height: CGFloat) -> NSRect {
        NSRect(x: badgeWidth, y: CGFloat(row) * height, width: rect.width - badgeWidth, height: height)
    }

    private static func drawBars(_ row: Row, in track: NSRect) {
        row.color.setFill()
        NSRect(x: track.minX, y: track.minY, width: track.width * row.fill, height: track.height).fill()
        if let marker = row.marker {
            NSColor.white.withAlphaComponent(0.85).setFill()
            let x = track.minX + min(max(track.width * marker, 1), track.width - 1)
            NSRect(x: x - 0.75, y: track.minY, width: 1.5, height: track.height).fill()
        }
    }

    private static func drawText(_ string: String, in rect: NSRect, size: CGFloat, alpha: CGFloat) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 1.5
        shadow.shadowOffset = .zero

        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(alpha),
            .shadow: shadow,
        ]
        let text = NSAttributedString(string: string, attributes: attributes)
        let textSize = text.size()
        text.draw(at: NSPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2))
    }
}
