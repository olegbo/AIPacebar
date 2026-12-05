import Foundation

/// Settings sent by the Mac so both platforms show the same providers and work pace.
public struct PillDisplaySettings: Codable, Equatable, Sendable {
    public let providers: [String]
    public let startMinute: Int
    public let endMinute: Int
    public let workdays: [Int]
    public let noWorkingTime: Bool
    public let timeZone: String

    public init(providers: [String], schedule: WorkSchedule, timeZone: TimeZone) {
        self.providers = providers
        startMinute = schedule.startMinute
        endMinute = schedule.endMinute
        workdays = schedule.workdays.sorted()
        noWorkingTime = schedule.hasNoWorkingTime
        self.timeZone = timeZone.identifier
    }

    public var schedule: WorkSchedule {
        WorkSchedule(startMinute: startMinute, endMinute: endMinute,
                     workdays: Set(workdays), hasNoWorkingTime: noWorkingTime)
    }

    public var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        if let zone = TimeZone(identifier: timeZone) { calendar.timeZone = zone }
        return calendar
    }

    public func pace(usedPercent: Double, resetAt: Date, date: Date) -> PacePill? {
        guard usedPercent.isFinite, date < resetAt else { return nil }
        return WeekProgress(utilization: usedPercent / 100, resetsAt: resetAt, now: date,
                            schedule: schedule, calendar: calendar).workPacePill
    }

    private enum CodingKeys: String, CodingKey {
        case providers, workdays
        case startMinute = "start_minute"
        case endMinute = "end_minute"
        case noWorkingTime = "no_working_time"
        case timeZone = "time_zone"
    }
}
