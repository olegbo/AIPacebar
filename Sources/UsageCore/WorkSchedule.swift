import Foundation

/// Working hours of the user. Weekdays use `Calendar` numbering: 1 = Sunday ... 7 = Saturday.
/// When `endMinute <= startMinute` the working interval crosses midnight.
public struct WorkSchedule: Equatable, Sendable {
    public let startMinute: Int
    public let endMinute: Int
    public let workdays: Set<Int>

    public static let standard = WorkSchedule(startMinute: 10 * 60, endMinute: 19 * 60, workdays: [2, 3, 4, 5, 6])

    public init(startMinute: Int, endMinute: Int, workdays: Set<Int>) {
        self.startMinute = max(0, min(startMinute, 24 * 60))
        self.endMinute = max(0, min(endMinute, 24 * 60))
        self.workdays = workdays.filter { (1...7).contains($0) }
    }

    /// Working interval crosses midnight, e.g. 22:00-02:00.
    public var isOvernight: Bool { endMinute < startMinute }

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
        guard to > from, !workdays.isEmpty, startMinute != endMinute else { return 0 }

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
        guard let start = calendar.date(byAdding: .minute, value: startMinute, to: day) else { return nil }
        let endOffset = endMinute > startMinute ? endMinute : endMinute + 24 * 60
        guard let end = calendar.date(byAdding: .minute, value: endOffset, to: day) else { return nil }
        return DateInterval(start: start, end: end)
    }
}
