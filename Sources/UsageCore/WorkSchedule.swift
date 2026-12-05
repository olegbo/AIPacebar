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
        guard let previousDay = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: from)) else { return 0 }
        var day = calendar.startOfDay(for: previousDay)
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
            // A day can begin at 01:00. Adding one day would carry that hour to the next date.
            guard let nextDay = calendar.dateInterval(of: .day, for: day)?.end, nextDay > day else { break }
            day = nextDay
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
        let dayStart = calendar.startOfDay(for: shifted)
        let rest = minute % minutesPerDay
        if rest == 0 { return dayStart }
        let first = calendar.dateComponents([.hour, .minute, .second], from: dayStart)
        let firstClockSecond = (first.hour ?? 0) * 3600 + (first.minute ?? 0) * 60 + (first.second ?? 0)
        // If midnight was skipped, preserve the offset from the start of the day. Foundation's
        // default lookup can return 01:00 for 00:30, rounding off the 30 minutes.
        if rest * 60 < firstClockSecond {
            return dayStart.addingTimeInterval(TimeInterval(rest * 60))
        }
        if let time = calendar.date(bySettingHour: rest / 60, minute: rest % 60, second: 0, of: dayStart),
           time >= dayStart, calendar.isDate(time, inSameDayAs: dayStart) {
            return time
        }
        return dayStart.addingTimeInterval(TimeInterval(rest * 60))
    }
}
