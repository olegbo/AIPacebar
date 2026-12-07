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

    @Test func equalHoursSavedByOlderVersionKeepTheCalendarPace() {
        withFreshDefaults { defaults in
            // As an older version wrote it: 10:00-10:00 on weekdays, no marker.
            defaults.set(600, forKey: "work.startMinute")
            defaults.set(600, forKey: "work.endMinute")
            defaults.set([2, 3, 4, 5, 6], forKey: "work.days")
            let store = SettingsStore(defaults: defaults)
            let loaded = store.loadSchedule()
            // The chosen days survive; only the meaning of the equal hours is the old one.
            #expect(loaded.workdays == [2, 3, 4, 5, 6])
            #expect(loaded.hasNoWorkingTime)
            #expect(!loaded.isRoundTheClock)
            // No working time, so the pace falls back to the calendar, as before the upgrade.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            #expect(loaded.workingSeconds(from: start, to: start + 7 * 24 * 3600, calendar: calendar) == 0)

            // An edit is a new choice: the days are kept and the old meaning is gone for good.
            let edited = loaded.replacing(endMinute: 18 * 60)
            #expect(edited == WorkSchedule(startMinute: 600, endMinute: 18 * 60, workdays: [2, 3, 4, 5, 6]))
            store.saveSchedule(loaded.togglingWorkday(7))
            let reloaded = store.loadSchedule()
            #expect(reloaded.workdays == [2, 3, 4, 5, 6, 7])
            #expect(!reloaded.hasNoWorkingTime)
            #expect(reloaded.isRoundTheClock)
        }
    }

    @Test func equalHoursSavedByThisVersionKeepTheChosenDays() {
        withFreshDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            let schedule = WorkSchedule(startMinute: 600, endMinute: 600, workdays: [2, 3, 4, 5, 6])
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
            for layout in [BarLayout(providers: [.claude, .codex]), BarLayout(providers: [.codex]),
                           BarLayout(providers: [.cursorModels, .cursorOtherModels]),
                           BarLayout(providers: [])] {
                store.saveLayout(layout)
                #expect(store.loadLayout() == layout)
            }
        }
    }

    @Test func readsProvidersSavedByOlderVersion() {
        withFreshDefaults { defaults in
            defaults.set(["codex", "claude"], forKey: "providers.enabled")
            defaults.set(true, forKey: "bar.stacked")
            #expect(SettingsStore(defaults: defaults).loadLayout()?.providers == [.claude, .codex])
        }
    }
}
