import Foundation
import Testing
@testable import UsageCore

@Suite struct SettingsStoreTests {
    func freshDefaults() -> UserDefaults {
        let name = "aipacebar-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func defaultsToStandardSchedule() {
        #expect(SettingsStore(defaults: freshDefaults()).loadSchedule() == .standard)
    }

    @Test func scheduleRoundTrip() {
        let store = SettingsStore(defaults: freshDefaults())
        let schedule = WorkSchedule(startMinute: 9 * 60, endMinute: 18 * 60, workdays: [2, 4, 6])
        store.saveSchedule(schedule)
        #expect(store.loadSchedule() == schedule)
    }

    @Test func layoutIsUnsetByDefault() {
        #expect(SettingsStore(defaults: freshDefaults()).loadLayout() == nil)
    }

    @Test func layoutRoundTrip() {
        let store = SettingsStore(defaults: freshDefaults())
        let stacked = BarLayout(providers: [.claude, .codex], stacked: true)
        store.saveLayout(stacked)
        #expect(store.loadLayout() == stacked)
        store.saveLayout(BarLayout(providers: [.codex], stacked: false))
        #expect(store.loadLayout() == BarLayout(providers: [.codex], stacked: false))
    }

    @Test func readsProvidersSavedByOlderVersion() {
        let defaults = freshDefaults()
        defaults.set(["codex"], forKey: "providers.enabled")
        #expect(SettingsStore(defaults: defaults).loadLayout() == BarLayout(providers: [.codex], stacked: false))
    }
}
