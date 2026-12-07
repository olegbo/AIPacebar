import AppKit
import UsageCore

/// One menu bar item holds the enabled provider rows or the fallback app icon.
@MainActor
final class PillItem {
    let statusItem: NSStatusItem

    init(menu: NSMenu) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = menu
    }

    func redraw(states: [ProviderState], schedule: WorkSchedule) {
        guard let button = statusItem.button else { return }
        if !states.isEmpty {
            let scale = button.window?.backingScaleFactor ?? 2
            button.image = StatusImage.render(states.map { $0.row(schedule: schedule) }, scale: scale)
            button.toolTip = states.map { $0.tooltip(schedule: schedule) }.joined(separator: "\n\n")
            button.setAccessibilityLabel(states.map { $0.accessibilityText(schedule: schedule) }.joined(separator: "; "))
        } else {
            let icon = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "AIPacebar")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "AIPacebar"
            button.setAccessibilityLabel("AIPacebar")
        }
    }
}
