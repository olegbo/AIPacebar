import Foundation
import Testing
@testable import UsageCore

let utc: Calendar = {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "UTC")!
    return cal
}()

/// 2026-11-30 is a Monday.
func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

@Suite struct WorkScheduleTests {
    let schedule = WorkSchedule(startMinute: 10 * 60, endMinute: 19 * 60, workdays: [2, 3, 4, 5, 6])

    @Test func countsOnlyWorkingHoursWithinOneDay() {
        let seconds = schedule.workingSeconds(from: date(30, 8), to: date(30, 12), calendar: utc)
        #expect(seconds == 2 * 3600)
    }

    @Test func fullWorkingDayIsNineHours() {
        let seconds = schedule.workingSeconds(from: date(30, 0), to: date(30, 23, 59), calendar: utc)
        #expect(seconds == 9 * 3600)
    }

    @Test func weekendIsNotCounted() {
        // Dec 5 is Saturday, Dec 6 is Sunday.
        let start = utc.date(from: DateComponents(year: 2026, month: 12, day: 5))!
        let end = utc.date(from: DateComponents(year: 2026, month: 12, day: 7))!
        #expect(schedule.workingSeconds(from: start, to: end, calendar: utc) == 0)
    }

    @Test func fullWeekIsFortyFiveHours() {
        let start = date(30, 0)
        let end = start.addingTimeInterval(7 * 86400)
        #expect(schedule.workingSeconds(from: start, to: end, calendar: utc) == 45 * 3600)
    }

    @Test func emptyOrInvertedRangeIsZero() {
        #expect(schedule.workingSeconds(from: date(30, 12), to: date(30, 12), calendar: utc) == 0)
        #expect(schedule.workingSeconds(from: date(30, 14), to: date(30, 12), calendar: utc) == 0)
    }

    @Test func overnightScheduleWrapsPastMidnight() {
        let night = WorkSchedule(startMinute: 22 * 60, endMinute: 2 * 60, workdays: [2])
        // Monday 22:00 -> Tuesday 02:00 = 4h.
        let seconds = night.workingSeconds(from: date(30, 0), to: date(30, 0).addingTimeInterval(2 * 86400), calendar: utc)
        #expect(seconds == 4 * 3600)
    }
}

/// Clock changes: the work hours must stay at the same time on the clock.
@Suite struct WorkScheduleDaylightSavingTests {
    let newYork: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }()
    /// 10:00-19:00 on Sundays, the day US clocks change.
    let sundays = WorkSchedule(startMinute: 10 * 60, endMinute: 19 * 60, workdays: [1])

    func local(month: Int, day: Int, hour: Int) -> Date {
        newYork.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @Test func springForwardKeepsClockTimes() {
        // 2026-03-08: clocks jump from 02:00 to 03:00.
        #expect(sundays.workingSeconds(from: local(month: 3, day: 8, hour: 10), to: local(month: 3, day: 8, hour: 11), calendar: newYork) == 3600)
        #expect(sundays.workingSeconds(from: local(month: 3, day: 8, hour: 19), to: local(month: 3, day: 8, hour: 20), calendar: newYork) == 0)
        #expect(sundays.workingSeconds(from: local(month: 3, day: 8, hour: 0), to: local(month: 3, day: 9, hour: 0), calendar: newYork) == 9 * 3600)
    }

    @Test func workdayIsKeptWhereClocksChangeAtMidnight() {
        // Beirut, 2026-03-29: the clock jumps from 00:00 to 01:00, so 00:30 doesn't exist.
        // A shift from 00:30 to 09:00 that Sunday starts 30 minutes into the day, at 01:30.
        var beirut = Calendar(identifier: .gregorian)
        beirut.timeZone = TimeZone(identifier: "Asia/Beirut")!
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let earlySundays = WorkSchedule(startMinute: 30, endMinute: 9 * 60, workdays: [1])
        // Saturday 22:00 local to Sunday 23:00 local, given in UTC to stay clear of the gap.
        let from = utc.date(from: DateComponents(year: 2026, month: 3, day: 28, hour: 20))!
        let to = utc.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 20))!
        #expect(earlySundays.workingSeconds(from: from, to: to, calendar: beirut) == 7.5 * 3600)
    }

    @Test func dayAfterMidnightClockChangeStartsAtMidnightAgain() {
        var beirut = Calendar(identifier: .gregorian)
        beirut.timeZone = TimeZone(identifier: "Asia/Beirut")!
        let earlyMondays = WorkSchedule(startMinute: 15, endMinute: 30, workdays: [2])
        let from = beirut.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 11))!
        let to = beirut.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 0, minute: 45))!
        #expect(earlyMondays.workingSeconds(from: from, to: to, calendar: beirut) == 15 * 60)
    }

    @Test func fallBackKeepsClockTimes() {
        // 2026-11-01: clocks go back from 02:00 to 01:00.
        #expect(sundays.workingSeconds(from: local(month: 11, day: 1, hour: 9), to: local(month: 11, day: 1, hour: 10), calendar: newYork) == 0)
        #expect(sundays.workingSeconds(from: local(month: 11, day: 1, hour: 18), to: local(month: 11, day: 1, hour: 19), calendar: newYork) == 3600)
        #expect(sundays.workingSeconds(from: local(month: 11, day: 1, hour: 0), to: local(month: 11, day: 2, hour: 0), calendar: newYork) == 9 * 3600)
    }
}

@Suite struct WorkScheduleEditingTests {
    let schedule = WorkSchedule.standard

    @Test func replacingHoursKeepsOtherFields() {
        let changed = schedule.replacing(startMinute: 8 * 60)
        #expect(changed == WorkSchedule(startMinute: 480, endMinute: schedule.endMinute, workdays: schedule.workdays))
        #expect(schedule.replacing(endMinute: 20 * 60).endMinute == 1200)
    }

    @Test func togglingWorkday() {
        #expect(schedule.togglingWorkday(7).workdays.contains(7))
        #expect(!schedule.togglingWorkday(2).workdays.contains(2))
    }

    @Test func overnightDetection() {
        #expect(!schedule.isOvernight)
        #expect(schedule.replacing(startMinute: 20 * 60).isOvernight)
    }

    @Test func sameStartAndEndIsA24HourShift() {
        let allDay = WorkSchedule(startMinute: 10 * 60, endMinute: 10 * 60, workdays: [2])
        #expect(allDay.isRoundTheClock)
        #expect(WorkSchedule(startMinute: 0, endMinute: 24 * 60, workdays: [2]).isRoundTheClock)
        #expect(!schedule.isRoundTheClock)
        #expect(!allDay.isOvernight)
        // Monday 10:00 -> Tuesday 10:00.
        let seconds = allDay.workingSeconds(from: date(30, 0), to: date(30, 0).addingTimeInterval(3 * 86400), calendar: utc)
        #expect(seconds == 24 * 3600)
    }
}
