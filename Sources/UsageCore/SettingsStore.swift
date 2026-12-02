import Foundation

/// Persists user settings in UserDefaults.
public struct SettingsStore {
    private enum Key {
        static let start = "work.startMinute"
        static let end = "work.endMinute"
        static let days = "work.days"
        /// Written with every schedule saved since equal hours came to mean a 24-hour shift.
        static let equalHoursAreFullDay = "work.equalHoursAreFullDay"
        static let providers = "providers.enabled"
        static let stacked = "bar.stacked"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadSchedule() -> WorkSchedule {
        let fallback = WorkSchedule.standard
        let start = defaults.object(forKey: Key.start) as? Int ?? fallback.startMinute
        let end = defaults.object(forKey: Key.end) as? Int ?? fallback.endMinute
        let days = (defaults.array(forKey: Key.days) as? [Int]).map(Set.init) ?? fallback.workdays
        // A schedule with equal hours saved by an older version (no marker) had no working
        // time at all, and the pace then followed the calendar through all seven days. Now
        // equal hours are a 24-hour shift on the chosen days only, which would change that
        // user's pace. Round the clock on every day is the same as the calendar, so the old
        // meaning is kept, and the menu shows what is actually in effect.
        if start == end, !defaults.bool(forKey: Key.equalHoursAreFullDay) {
            return WorkSchedule(startMinute: start, endMinute: end, workdays: Set(1...7))
        }
        return WorkSchedule(startMinute: start, endMinute: end, workdays: days)
    }

    public func saveSchedule(_ schedule: WorkSchedule) {
        defaults.set(schedule.startMinute, forKey: Key.start)
        defaults.set(schedule.endMinute, forKey: Key.end)
        defaults.set(schedule.workdays.sorted(), forKey: Key.days)
        defaults.set(true, forKey: Key.equalHoursAreFullDay)
    }

    /// `nil` until the user picks a layout, so the app can choose one by what is installed.
    public func loadLayout() -> BarLayout? {
        guard let raw = defaults.array(forKey: Key.providers) as? [String] else { return nil }
        let providers = Set(raw.compactMap(ProviderID.init))
        guard !providers.isEmpty else { return nil }
        return BarLayout(providers: providers, stacked: defaults.bool(forKey: Key.stacked))
    }

    public func saveLayout(_ layout: BarLayout) {
        defaults.set(layout.providers.map(\.rawValue), forKey: Key.providers)
        defaults.set(layout.stacked, forKey: Key.stacked)
    }
}
