import SwiftUI

struct PhonePill: View {
    let source: UsageSource
    let reading: Reading?
    let date: Date
    var height: CGFloat = 29
    var monochrome = false
    var demo = false

    var body: some View {
        let pace = reading.flatMap { PacePill(usedPercent: $0.usedPercent, resetsAt: $0.resetAt, now: date) }
        let stale = !demo && pace != nil && (reading.map { date >= $0.staleAt } ?? false)
        PacePillView(brand: source == .claude ? .claude : .codex, pace: pace,
                     height: height, monochrome: monochrome, stale: stale)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(source.title))
            .accessibilityValue(accessibleValue(pace, stale: stale))
    }

    private func accessibleValue(_ pace: PacePill?, stale: Bool) -> Text {
        guard let pace else {
            return reading == nil ? Text("No reading yet") : Text("Waiting for a new window")
        }
        let used = pace.usedUnits
        let elapsed = pace.elapsedUnits
        return stale
            ? Text("\(used) out of 7 used, \(elapsed) of 7 days elapsed. Out of date.")
            : Text("\(used) out of 7 used, \(elapsed) of 7 days elapsed.")
    }
}
