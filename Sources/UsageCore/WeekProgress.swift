import Foundation

/// Weekly limit usage compared with how much of the week's working time has passed.
public struct WeekProgress: Equatable, Sendable {
    public static let daysInWindow = 7.0
    private static let windowLength: TimeInterval = 7 * 86400
    /// Usage may run this many "days" ahead of the work pace before it is considered a problem.
    private static let toleranceDays = 0.7

    public enum Status: Equatable, Sendable {
        case underPace, slightlyOver, overPace
    }

    /// Fraction of the weekly limit spent, 0...1.
    public let utilization: Double
    public let windowStart: Date
    public let resetsAt: Date
    public let now: Date
    public let workedSeconds: TimeInterval
    public let totalWorkSeconds: TimeInterval

    public init(utilization: Double, resetsAt: Date, now: Date, schedule: WorkSchedule, calendar: Calendar) {
        self.utilization = max(0, min(utilization, 1))
        self.resetsAt = resetsAt
        self.windowStart = resetsAt.addingTimeInterval(-Self.windowLength)
        self.now = now

        let clampedNow = min(max(now, windowStart), resetsAt)
        self.workedSeconds = schedule.workingSeconds(from: windowStart, to: clampedNow, calendar: calendar)
        self.totalWorkSeconds = schedule.workingSeconds(from: windowStart, to: resetsAt, calendar: calendar)
    }

    public var usedDays: Double { utilization * Self.daysInWindow }

    public var elapsedFraction: Double {
        let elapsed = now.timeIntervalSince(windowStart) / Self.windowLength
        return max(0, min(elapsed, 1))
    }

    public var elapsedDays: Double { elapsedFraction * Self.daysInWindow }

    /// The Mac pill only uses the configured schedule, including when there are no scheduled hours.
    public var workPacePill: PacePill? {
        guard now < resetsAt else { return nil }
        return PacePill(used: utilization, elapsed: scheduledWorkFraction ?? 0)
    }

    public var scheduledWorkFraction: Double? {
        totalWorkSeconds > 0 ? workedSeconds / totalWorkSeconds : nil
    }

    /// Share of this window's working time already gone. Falls back to calendar time
    /// when the schedule has no working hours inside the window.
    public var workFraction: Double {
        scheduledWorkFraction ?? elapsedFraction
    }

    /// How many of the 7 "days" one could have spent by now at an even pace over working time.
    public var paceDays: Double { workFraction * Self.daysInWindow }

    public var timeUntilReset: TimeInterval { max(0, resetsAt.timeIntervalSince(now)) }

    public var status: Status {
        let delta = usedDays - paceDays
        if delta <= 0 { return .underPace }
        return delta <= Self.toleranceDays ? .slightlyOver : .overPace
    }
}
