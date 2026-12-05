import AppKit
import UsageCore

/// A provider pill, or the plain app icon that keeps the menu reachable when both are off.
@MainActor
final class PillItem {
    let provider: ProviderID?
    let statusItem: NSStatusItem

    init(provider: ProviderID?, menu: NSMenu) {
        self.provider = provider
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = menu
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func redraw(state: ProviderState?, schedule: WorkSchedule) {
        guard let button = statusItem.button else { return }
        if let state {
            button.image = StatusImage.render(state.row(schedule: schedule), scale: button.window?.backingScaleFactor ?? 2)
            button.toolTip = state.tooltip(schedule: schedule)
            button.setAccessibilityLabel(state.accessibilityText(schedule: schedule))
        } else {
            let icon = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: "AIPacebar")
            icon?.isTemplate = true
            button.image = icon
            button.toolTip = "AIPacebar"
            button.setAccessibilityLabel("AIPacebar")
        }
    }
}
