import AppKit
import UsageCore

/// A menu bar pill showing one provider, or several stacked as rows.
@MainActor
final class PillItem {
    let providers: [ProviderID]
    let statusItem: NSStatusItem

    init(providers: [ProviderID], menu: NSMenu) {
        self.providers = providers
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.menu = menu
    }

    func remove() {
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    func redraw(states: [ProviderState], schedule: WorkSchedule) {
        guard let button = statusItem.button else { return }
        button.image = StatusImage.render(states.map { $0.row() }, scale: button.window?.backingScaleFactor ?? 2)
        button.toolTip = states.map { $0.tooltip(schedule: schedule) }.joined(separator: "\n\n")
        button.setAccessibilityLabel(states.map { $0.accessibilityText() }.joined(separator: "; "))
    }
}
