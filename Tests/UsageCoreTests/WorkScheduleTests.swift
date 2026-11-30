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
}
