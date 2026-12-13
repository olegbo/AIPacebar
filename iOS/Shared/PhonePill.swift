import SwiftUI

struct PhonePill: View {
    let source: UsageSource
    let reading: Reading?
    let date: Date
    var display: PillDisplaySettings?
    var height: CGFloat = 29
    var monochrome = false
    var demo = false
    var showDemoBadge = false

    var body: some View {
        let pace = reading.flatMap { reading in
            if let display {
                return display.pace(usedPercent: reading.usedPercent, resetAt: reading.resetAt, date: date)
            }
            return PacePill(usedPercent: reading.usedPercent, resetsAt: reading.resetAt, now: date)
        }
        let stale = !demo && pace != nil && (reading.map { date >= $0.staleAt } ?? false)
        // Fit the pointer within the original row budget, including on the lock screen.
        let markerOutset: CGFloat = switch height {
        case ...16: PacePillView.usageMarkerOutset
        case 38...: 5.5
        default: 4.5
        }
        PacePillView(brand: source == .claude ? .claude : .codex, pace: pace,
                     height: height - markerOutset, monochrome: monochrome, stale: stale,
                     badge: demo && showDemoBadge ? Text("Demo") : nil, highContrastBands: true,
                     marksInBorder: true, markerOutset: markerOutset)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(demo ? Text("\(source.title), demo data") : Text(source.title))
            .accessibilityValue(accessibleValue(pace, stale: stale))
    }

    private func accessibleValue(_ pace: PacePill?, stale: Bool) -> Text {
        guard let pace else {
            return reading == nil ? Text("No reading yet") : Text("Waiting for a new window")
        }
        let used = pace.usedUnits
        let elapsed = pace.elapsedUnits
        if display != nil {
            return stale
                ? Text("\(used) out of 7 used, \(elapsed) out of 7 work-time units elapsed. Out of date.")
                : Text("\(used) out of 7 used, \(elapsed) out of 7 work-time units elapsed.")
        }
        return stale
            ? Text("\(used) out of 7 used, \(elapsed) of 7 days elapsed. Out of date.")
            : Text("\(used) out of 7 used, \(elapsed) of 7 days elapsed.")
    }
}
