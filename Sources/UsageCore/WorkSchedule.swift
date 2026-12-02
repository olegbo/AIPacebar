import Foundation

/// Working hours of the user. Weekdays use `Calendar` numbering: 1 = Sunday ... 7 = Saturday.
/// When `endMinute <= startMinute` the working interval crosses midnight; equal values mean
/// a 24-hour shift that starts at that time.
public struct WorkSchedule: Equatable, Sendable {
    public let startMinute: Int
    public let endMinute: Int
    public let workdays: Set<Int>
    /// True only for a schedule with equal hours saved by a version in which that meant "no
    /// working time": the pace then follows the calendar (see WeekProgress.workFraction).
    /// Kept so an upgrade doesn't change that user's pace; any edit of the schedule clears it,
    /// and equal hours then mean a 24-hour shift on the chosen days.
    public let hasNoWorkingTime: Bool

    public static let standard = WorkSchedule(startMinute: 10 * 60, endMinute: 19 * 60, workdays: [2, 3, 4, 5, 6])

    public init(startMinute: Int, endMinute: Int, workdays: Set<Int>, hasNoWorkingTime: Bool = false) {
        self.startMinute = max(0, min(startMinute, 24 * 60))
        self.endMinute = max(0, min(endMinute, 24 * 60))
        self.workdays = workdays.filter { (1...7).contains($0) }
        self.hasNoWorkingTime = hasNoWorkingTime && self.startMinute == self.endMinute
    }

    /// Working interval crosses midnight, e.g. 22:00-02:00.
    public var isOvernight: Bool { endMinute < startMinute }

    /// A 24-hour shift: same start and end (e.g. 10:00-10:00), or 00:00-24:00.
    public var isRoundTheClock: Bool {
        !hasNoWorkingTime && (endMinute == startMinute || (startMinute == 0 && endMinute == 24 * 60))
    }

    public func replacing(startMinute: Int? = nil, endMinute: Int? = nil) -> WorkSchedule {
        WorkSchedule(startMinute: startMinute ?? self.startMinute,
                     endMinute: endMinute ?? self.endMinute,
                     workdays: workdays)
    }

    public func togglingWorkday(_ weekday: Int) -> WorkSchedule {
        let days = workdays.contains(weekday) ? workdays.subtracting([weekday]) : workdays.union([weekday])
        return WorkSchedule(startMinute: startMinute, endMinute: endMinute, workdays: days)
    }

    /// Seconds of working time inside `[from, to)`.
    public func workingSeconds(from: Date, to: Date, calendar: Calendar) -> TimeInterval {
        guard to > from, !workdays.isEmpty, !hasNoWorkingTime else { return 0 }

        // Start one day earlier so an overnight shift that began yesterday is counted.
        var day = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: from))!
        var total: TimeInterval = 0

        while day < to {
            if workdays.contains(calendar.component(.weekday, from: day)),
               let interval = workInterval(on: day, calendar: calendar) {
                let overlapStart = max(interval.start, from)
                let overlapEnd = min(interval.end, to)
                if overlapEnd > overlapStart {
                    total += overlapEnd.timeIntervalSince(overlapStart)
                }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return total
    }

    private func workInterval(on day: Date, calendar: Calendar) -> DateInterval? {
        let endOffset = endMinute > startMinute ? endMinute : endMinute + 24 * 60
        guard let start = wallClock(startMinute, after: day, calendar: calendar),
              let end = wallClock(endOffset, after: day, calendar: calendar), end > start else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// The moment the clock shows `minute` minutes past the midnight that starts `day`; values of
    /// 24 hours and more fall on the following days. Set as a clock time, not added as elapsed
    /// minutes, so a daylight-saving change earlier that day does not shift the work hours.
    private func wallClock(_ minute: Int, after day: Date, calendar: Calendar) -> Date? {
        let minutesPerDay = 24 * 60
        guard let shifted = calendar.date(byAdding: .day, value: minute / minutesPerDay, to: day) else { return nil }
        let midnight = calendar.startOfDay(for: shifted)
        let rest = minute % minutesPerDay
        if rest == 0 { return midnight }
        // Where clocks change at midnight (Beirut, Havana) the day starts at 01:00 and a time
        // like 00:30 doesn't exist: the lookup then fails or lands on another day. Such a time
        // is counted as that many minutes into the day instead, so the day isn't lost.
        if let time = calendar.date(bySettingHour: rest / 60, minute: rest % 60, second: 0, of: midnight),
           time >= midnight, calendar.isDate(time, inSameDayAs: midnight) {
            return time
        }
        return midnight.addingTimeInterval(TimeInterval(rest * 60))
    }
}
