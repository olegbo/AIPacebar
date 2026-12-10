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
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadSchedule() -> WorkSchedule {
        loadSavedSchedule() ?? .standard
    }

    public func loadSavedSchedule() -> WorkSchedule? {
        guard defaults.object(forKey: Key.start) != nil || defaults.object(forKey: Key.end) != nil
                || defaults.object(forKey: Key.days) != nil else { return nil }
        return Self.legacySchedule(read: defaults.object(forKey:))
    }

    /// Only the known UI preferences can be imported from a previous build.
    public static func legacySchedule(in values: [String: Any]) -> WorkSchedule? {
        guard values[Key.start] != nil || values[Key.end] != nil || values[Key.days] != nil else { return nil }
        return legacySchedule(read: { values[$0] })
    }

    private static func legacySchedule(read: (String) -> Any?) -> WorkSchedule {
        let fallback = WorkSchedule.standard
        let start = read(Key.start) as? Int ?? fallback.startMinute
        let end = read(Key.end) as? Int ?? fallback.endMinute
        let days = (read(Key.days) as? [Int]).map(Set.init) ?? fallback.workdays
        // A schedule with equal hours saved by an older version (no marker) had no working
        // time at all, and the pace then followed the calendar. Now equal hours are a 24-hour
        // shift on the chosen days, which would change that user's pace, so the old meaning
        // is kept until they edit the schedule. The chosen days are loaded as they are.
        let legacy = start == end && (read(Key.equalHoursAreFullDay) as? Bool) != true
        return WorkSchedule(startMinute: start, endMinute: end, workdays: days, hasNoWorkingTime: legacy)
    }

    public func saveSchedule(_ schedule: WorkSchedule) {
        defaults.set(schedule.startMinute, forKey: Key.start)
        defaults.set(schedule.endMinute, forKey: Key.end)
        defaults.set(schedule.workdays.sorted(), forKey: Key.days)
        defaults.set(true, forKey: Key.equalHoursAreFullDay)
    }

    /// `nil` until the user picks a layout, so the app can choose one by what is installed.
    public func loadLayout() -> BarLayout? {
        Self.legacyLayout(in: defaults.array(forKey: Key.providers))
    }

    public static func legacyLayout(in values: [String: Any]) -> BarLayout? {
        legacyLayout(in: values[Key.providers])
    }

    private static func legacyLayout(in value: Any?) -> BarLayout? {
        guard let raw = value as? [String] else { return nil }
        let providers = Set(raw.compactMap(ProviderID.init))
        // An intentionally empty array means both providers are off. Ignore old stacking settings.
        return raw.isEmpty || !providers.isEmpty ? BarLayout(providers: providers) : nil
    }

    public func saveLayout(_ layout: BarLayout) {
        defaults.set(layout.providers.map(\.rawValue), forKey: Key.providers)
    }
}
