import Foundation
import Testing
@testable import UsageCore

@Suite struct SettingsStoreTests {
    /// Runs `body` with an empty defaults suite and removes the suite afterwards,
    /// so test runs don't pile up preference files.
    func withFreshDefaults(_ body: (UserDefaults) -> Void) {
        let name = "aipacebar-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        body(defaults)
    }

    @Test func defaultsToStandardSchedule() {
        withFreshDefaults { defaults in
            #expect(SettingsStore(defaults: defaults).loadSchedule() == .standard)
        }
    }

    @Test func scheduleRoundTrip() {
        withFreshDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            let schedule = WorkSchedule(startMinute: 9 * 60, endMinute: 18 * 60, workdays: [2, 4, 6])
            store.saveSchedule(schedule)
            #expect(store.loadSchedule() == schedule)
        }
    }

    @Test func layoutIsUnsetByDefault() {
        withFreshDefaults { defaults in
            #expect(SettingsStore(defaults: defaults).loadLayout() == nil)
        }
    }

    @Test func layoutRoundTrip() {
        withFreshDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            let stacked = BarLayout(providers: [.claude, .codex], stacked: true)
            store.saveLayout(stacked)
            #expect(store.loadLayout() == stacked)
            store.saveLayout(BarLayout(providers: [.codex], stacked: false))
            #expect(store.loadLayout() == BarLayout(providers: [.codex], stacked: false))
        }
    }

    @Test func readsProvidersSavedByOlderVersion() {
        withFreshDefaults { defaults in
            defaults.set(["codex"], forKey: "providers.enabled")
            #expect(SettingsStore(defaults: defaults).loadLayout() == BarLayout(providers: [.codex], stacked: false))
        }
    }
}
